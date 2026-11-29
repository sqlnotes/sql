/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/010-Jobs/modules/1070%20Procedures/z.usp_WorkerPoolStart.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/010-Jobs/docs/architecture.md#worker-pools

Runs the tasks named for an action and waits for the temporary Agent jobs.
Waits for SQL Server Agent to remove the jobs after completion.
*/
create or alter procedure z.usp_WorkerPoolStart
(
	@ActionID uniqueidentifier,
	@WorkerCount int
)
as
begin
	set nocount, xact_abort on;
	set transaction isolation level read committed;

	if @@trancount > 0 or @@options & 2 = 2
		throw 50000, 'Starting a worker pool requires no transaction and implicit transactions off.', 1;
	if @WorkerCount is null or @WorkerCount <= 0
		throw 50000, 'Worker count must be positive.', 1;

	declare @ParentContext varbinary(128) = z.fn_WorkerPoolParentContext(@ActionID);
	if not exists (
						select	1
						from sys.dm_exec_requests r
						where r.session_id = @@spid
							and r.context_info = @ParentContext
							and datalength(r.context_info) = datalength(@ParentContext)
					)
		throw 50000, 'Start requires the active worker pool marker on the parent request.', 1;

	declare	@ActionHex char(32) = lower(convert(char(32), convert(binary(16), @ActionID), 2)),
			@JobNamePrefix nvarchar(60), @ServiceName nvarchar(255), @Command nvarchar(max),
			@ScheduleResource nvarchar(255) = z.fn_ResourceSQLScheduleOperation(), @ScheduleSlot int;
	select	@JobNamePrefix = N'WorkerPool_' + @ActionHex + N'_';

	declare @Workers table(WorkerNumber int not null primary key, JobID uniqueidentifier not null unique, StartRequested bit not null default (0), ErrorNumber int,ErrorMessage nvarchar(4000));

	declare	@StartedAtUTC datetime2(7) = sysutcdatetime(), @WorkerNumber int, @JobID uniqueidentifier,
			@Description nvarchar(512), @NativeResult int, @CleanupStatus varchar(8),
			@StoppedWorkerCount int, @ErrorMessage nvarchar(4000);
	declare cWorkers cursor local fast_forward for select JobID from @Workers order by WorkerNumber;

	begin try
		if datalength(N'z_' + quotename(db_name(), '(') + N'_' + @JobNamePrefix + convert(nvarchar(11), @WorkerCount)) > 256
			throw 50000, 'The database name is too long for unique Agent worker pool job names.', 1;

		begin tran;
		exec @ScheduleSlot = z.usp_AcquireSemaphore @SemaphoreName = @ScheduleResource, @TotalCount = 1,
			@LockOwner = 'Transaction', @LockTimeout = 15000;
		if @ScheduleSlot <= 0
			throw 50000, 'Could not acquire the database schedule operation lock.', 1;

		select	@WorkerNumber = 1;
		while 1 = 1
		begin
			select	@ServiceName = @JobNamePrefix + convert(nvarchar(11), @WorkerNumber),
					@Command = N'exec z.usp_WorkerPoolExecutor @ActionID = N''' + convert(nvarchar(36), @ActionID)
						+ N''', @WorkerNumber = ' + convert(nvarchar(11), @WorkerNumber) + N';',
					@JobID = null;

			if z.fn_GetServiceJobID(@ServiceName) is not null
				throw 50000, 'A SQL Server Agent job with this worker pool name already exists.', 1;
			exec z.usp_CreateServiceJob @Name = @ServiceName, @Command = @Command, @Description = N'Temporary Schema Z worker pool job.',
				@CreateSchedule = 0, @DeleteAfterExecution = 3, @SetJobOwnerToSA = 0, @JobID = @JobID output;

			select	@Description = (
				select	N'SchemaZWorkerPool' [Type], db_id() DatabaseID, @ActionID ActionID, @WorkerNumber WorkerNumber, @JobID JobID,
						N'Ready' [Status]
				for json path, without_array_wrapper
			);
			exec @NativeResult = msdb.dbo.sp_update_job @job_id = @JobID, @description = @Description;
			if @NativeResult <> 0
				throw 50000, 'SQL Server Agent could not register the worker job.', 1;
			insert into @Workers (WorkerNumber, JobID) values (@WorkerNumber, @JobID);

			if @WorkerNumber = @WorkerCount
				break;
			select	@WorkerNumber += 1;
		end;
		commit;

		open cWorkers;
		while 1 = 1
		begin
			fetch next from cWorkers into @JobID;
			if @@fetch_status <> 0
				break;
			begin try
				exec @NativeResult = msdb.dbo.sp_start_job @job_id = @JobID;
				if @NativeResult <> 0
					throw 50000, 'SQL Server Agent rejected the worker job start.', 1;
				update @Workers set StartRequested = 1 where JobID = @JobID;
			end try
			begin catch
				update @Workers
					set ErrorNumber = error_number(), ErrorMessage = left(z.fn_GetFullErrorMessage(), 4000)
				where JobID = @JobID;
			end catch;
		end;
		close cWorkers;
		deallocate cWorkers;

		if exists (select 1 from @Workers where StartRequested = 1)
			waitfor delay '00:00:03';

		-- Rejected starts leave idle jobs for WorkerPoolCleanup.
		while exists (
			select	1
			from @Workers w
				inner join msdb.dbo.sysjobs j on j.job_id = w.JobID
			where w.StartRequested = 1
				and w.ErrorNumber is null
		)
		begin
			select	@JobID = null;
			select	top (1) @JobID = w.JobID
			from @Workers w
				inner join msdb.dbo.sysjobs j on j.job_id = w.JobID
				inner join msdb.dbo.sysjobactivity a on a.job_id = j.job_id
				inner join msdb.dbo.sysjobhistory h on h.instance_id = a.job_history_id and h.job_id = j.job_id
			where w.StartRequested = 1
				and w.ErrorNumber is null
				and a.session_id = (select max(session_id) from msdb.dbo.sysjobactivity)
				and a.stop_execution_date is not null
				and h.step_id = 0
				and h.run_status = 3
				and z.fn_IsSQLJobRunning(w.JobID) = 0
			order by w.WorkerNumber;

			if @JobID is null
			begin
				waitfor delay '00:00:01';
				continue;
			end;

			select	@ErrorMessage = N'SQL Server Agent stopped the worker before it completed.';
			begin try
				exec @NativeResult = msdb.dbo.sp_delete_job @job_id = @JobID, @delete_unused_schedule = 0, @delete_history = 1;
				if @NativeResult <> 0
					throw 50000, 'SQL Server Agent could not delete the stopped worker job.', 1;
			end try
			begin catch
				select	@ErrorMessage = left(concat(@ErrorMessage, N' ', z.fn_GetFullErrorMessage()), 4000);
			end catch;
			update @Workers
				set ErrorNumber = 50000, ErrorMessage = @ErrorMessage
			where JobID = @JobID;
		end;

		select	@CleanupStatus = iif(not exists (
					select	1
					from @Workers w
						inner join msdb.dbo.sysjobs j on j.job_id = w.JobID
				), 'Cleaned', 'NotRun');
		set context_info 0x;
	end try
	begin catch
		if @@trancount > 0
			rollback;
		set context_info 0x;
		throw;
	end catch;

	select	@StoppedWorkerCount = count(*) from @Workers where StartRequested = 1 and ErrorNumber is not null;

	select	@ActionID ActionID,
			iif(@CleanupStatus = 'Cleaned' and count(ErrorNumber) = 0, N'Succeeded', N'Incomplete') Status,
			@StartedAtUTC StartedAtUTC, sysutcdatetime() FinishedAtUTC, count(*) WorkerCount,
			count(case when StartRequested = 1 then 1 end) StartRequestsAccepted,
			count(case when StartRequested = 0 then 1 end) StartFailures, @StoppedWorkerCount StoppedWorkers,
			@CleanupStatus CleanupStatus
	from @Workers;

	select	@ActionID ActionID, WorkerNumber, JobID, StartRequested,
			case when StartRequested = 0 then N'StartFailed' when ErrorNumber is not null then N'Incomplete' else N'JobRemoved' end Status,
			ErrorNumber, ErrorMessage
	from @Workers
	order by WorkerNumber;

	if @StoppedWorkerCount > 0
	begin
		select	@ErrorMessage = concat(N'Worker pool incomplete. SQL Server Agent stopped ', @StoppedWorkerCount,
						N' worker job', iif(@StoppedWorkerCount = 1, N'.', N's.'));
		throw 50000, @ErrorMessage, 1;
	end;
end;
