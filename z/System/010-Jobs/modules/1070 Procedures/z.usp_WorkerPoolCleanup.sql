/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/010-Jobs/modules/1070%20Procedures/z.usp_WorkerPoolCleanup.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/010-Jobs/docs/architecture.md

Removes idle jobs and leftover task procedures from abandoned worker pools.
*/
create or alter procedure z.usp_WorkerPoolCleanup
(
	@ActionID uniqueidentifier = null,
	@Status varchar(8) = null output,
	@ReturnResults bit = 1
)
as
begin
	set nocount, xact_abort on;
	set transaction isolation level read committed;
	set cursor_close_on_commit off;
	if @@trancount > 0 or @@options & 2 = 2
		throw 50000, 'Worker pool cleanup requires autocommit mode.', 1;

	declare	@TaskNameRoot nvarchar(15) = N'usp_WorkerPool_',
			@JobNameRoot nvarchar(300) = N'z_' + quotename(db_name(), '(') + N'_WorkerPool_',
			@PoolActionID uniqueidentifier, @ActionHex char(32), @TaskPrefix nvarchar(53), @ActionJobPrefix nvarchar(300),
			@CleanupLock nvarchar(200), @CleanupSlot int,
			@AgentSessionID int, @AgentRunning bit, @JobID uniqueidentifier, @DeleteResult int,
			@ObjectID int, @ProcedureName sysname, @QualifiedProcedureName nvarchar(258), @DropSql nvarchar(300),
			@TaskSemaphore nvarchar(200), @TaskSlot int, @Outcome varchar(8), @ErrorNumber int, @ErrorMessage nvarchar(4000);
	select	@Status = null;
	declare @CandidateJobs table(ActionID uniqueidentifier not null, JobID uniqueidentifier not null primary key);
	insert into @CandidateJobs(ActionID, JobID)
		select	a.ActionID, j.job_id
		from msdb.dbo.sysjobs j
			cross apply (values (case when isjson(j.description) = 1 then j.description else N'{}' end)) d(Description)
			cross apply (values (try_convert(uniqueidentifier, json_value(d.Description, '$.ActionID')))) a(ActionID)
		where left(j.name collate Latin1_General_100_BIN2, len(@JobNameRoot)) = @JobNameRoot
			and json_value(d.Description, '$.Type') collate Latin1_General_100_BIN2 = N'SchemaZWorkerPool'
			and try_convert(int, json_value(d.Description, '$.DatabaseID')) = db_id()
			and try_convert(uniqueidentifier, json_value(d.Description, '$.JobID')) = j.job_id
			and a.ActionID is not null
			and (@ActionID is null or a.ActionID = @ActionID);

	declare @PoolJobs table(JobID uniqueidentifier not null primary key);
	declare @Results table
	(
		ActionID uniqueidentifier not null primary key,
		Status varchar(8) not null,
		ErrorNumber int,
		ErrorMessage nvarchar(4000)
	);

	declare cPools cursor local forward_only static read_only for
		select	c.ActionID from @CandidateJobs c where @ActionID is null
		union
		select	a.ActionID
		from sys.procedures p
			cross apply (values (substring(p.name, len(@TaskNameRoot) + 1, 32))) h(ActionHex)
			cross apply (values (try_convert(uniqueidentifier, try_convert(binary(16), h.ActionHex, 2)))) a(ActionID)
		where @ActionID is null
			and p.schema_id = schema_id(N'z')
			and p.type = 'P'
			and left(p.name collate Latin1_General_100_BIN2, len(@TaskNameRoot)) = @TaskNameRoot
			and h.ActionHex collate Latin1_General_100_BIN2 = lower(convert(char(32), convert(binary(16), a.ActionID), 2))
			and substring(p.name collate Latin1_General_100_BIN2, len(@TaskNameRoot) + 33, 6) = N'_Task_'
			and datalength(p.name) > 2 * (len(@TaskNameRoot) + 38)
		union
		select	@ActionID where @ActionID is not null;

	open cPools;
	while 1 = 1
	begin
		fetch next from cPools into @PoolActionID;
		if @@fetch_status <> 0
			break;

		select	@ActionHex = lower(convert(char(32), convert(binary(16), @PoolActionID), 2)),
				@Outcome = 'Cleaned', @ErrorNumber = null, @ErrorMessage = null;
		select	@TaskPrefix = @TaskNameRoot + @ActionHex + N'_Task_', @ActionJobPrefix = @JobNameRoot + @ActionHex + N'_',
				@CleanupLock = N'z.WorkerPoolCleanup:' + @ActionHex;
		delete from @PoolJobs;

		begin try
			begin tran;
			exec @CleanupSlot = z.usp_AcquireSemaphore @SemaphoreName = @CleanupLock, @LockTimeout = 0;
			if @CleanupSlot <= 0 and @CleanupSlot <> -1
				throw 50000, 'SQL Server could not lock an action for worker pool cleanup.', 1;
			if @CleanupSlot = -1 or z.fn_WorkerPoolIsParentActive(@PoolActionID) = 1
				select	@Outcome = 'Deferred';
			else
			begin
				-- Re-read jobs after checking the parent. It may have prepared jobs during discovery.
				delete from @CandidateJobs where ActionID = @PoolActionID;
				insert into @CandidateJobs(ActionID, JobID)
					select	@PoolActionID, j.job_id
					from msdb.dbo.sysjobs j
					where left(j.name collate Latin1_General_100_BIN2, len(@ActionJobPrefix)) = @ActionJobPrefix;

				insert into @PoolJobs(JobID)
					select	j.job_id
					from @CandidateJobs c
						inner join msdb.dbo.sysjobs j with (updlock, holdlock) on j.job_id = c.JobID
						cross apply openjson(case when isjson(j.description) = 1 then j.description else N'{}' end) with
						(
							Type nvarchar(4000), DatabaseID nvarchar(4000), ActionID nvarchar(4000), JobID nvarchar(4000),
							WorkerNumber nvarchar(4000), Status nvarchar(4000)
						) p
						cross apply (values (try_convert(int, p.WorkerNumber))) v(WorkerNumber)
						cross apply (values (z.fn_GetServiceJobName(N'WorkerPool_' + @ActionHex + N'_' + convert(nvarchar(11), v.WorkerNumber)))) n(JobName)
					where c.ActionID = @PoolActionID
						and p.Type collate Latin1_General_100_BIN2 = N'SchemaZWorkerPool'
						and try_convert(int, p.DatabaseID) = db_id()
						and try_convert(uniqueidentifier, p.ActionID) = @PoolActionID
						and try_convert(uniqueidentifier, p.JobID) = j.job_id
						and v.WorkerNumber > 0
						and j.name collate Latin1_General_100_BIN2 = n.JobName
						and datalength(j.name) = datalength(n.JobName)
						and p.Status collate Latin1_General_100_BIN2 in ('Prepared', 'Ready', 'Entered', 'Succeeded', 'Failed', 'NotStarted', 'Interrupted');

				select	@AgentRunning = z.fn_IsSQLAgentRunning(),
						@AgentSessionID = (select max(a.session_id) from msdb.dbo.sysjobactivity a);
				if exists (
					select	1
					from @PoolJobs j
					where z.fn_IsSQLJobRunning(j.JobID) = 1 or (@AgentRunning = 1 and exists (
						select	1
						from msdb.dbo.sysjobactivity a
						where a.job_id = j.JobID and a.session_id = @AgentSessionID
							and (a.run_requested_date is not null or a.start_execution_date is not null)
							and a.stop_execution_date is null
					))
				)
					select	@Outcome = 'Deferred';
				else
				begin
					declare cTasks cursor local forward_only static read_only for
						select	p.object_id, p.name
						from sys.procedures p
						where p.schema_id = schema_id(N'z')
							and p.type = 'P'
							and left(p.name collate Latin1_General_100_BIN2, len(@TaskPrefix)) = @TaskPrefix
							and datalength(p.name) > datalength(@TaskPrefix)
						order by p.name;
					open cTasks;
					while 1 = 1
					begin
						fetch next from cTasks into @ObjectID, @ProcedureName;
						if @@fetch_status <> 0
							break;

						select	@TaskSemaphore = concat(N'z.WorkerPoolTask:', @ObjectID);
						exec @TaskSlot = z.usp_AcquireSemaphore @SemaphoreName = @TaskSemaphore, @LockTimeout = 0;
						if @TaskSlot = -1
						begin
							select	@Outcome = 'Deferred';
							continue;
						end;
						if @TaskSlot <= 0
							throw 50000, 'SQL Server could not lock a task for worker pool cleanup.', 1;

						select	@QualifiedProcedureName = N'[z].' + quotename(@ProcedureName);
						if object_id(@QualifiedProcedureName, N'P') = @ObjectID
						begin
							select	@DropSql = N'drop procedure ' + @QualifiedProcedureName + N';';
							exec(@DropSql);
						end;
					end;
					close cTasks;
					deallocate cTasks;

					while @Outcome = 'Cleaned'
					begin
						select	top (1) @JobID = JobID from @PoolJobs order by JobID;
						if @@rowcount = 0
							break;

						exec @DeleteResult = msdb.dbo.sp_delete_job @job_id = @JobID, @delete_unused_schedule = 0, @delete_history = 1;
						if @DeleteResult <> 0
						begin
							select	@ErrorMessage = concat(N'SQL Server Agent could not delete worker job ', @JobID, N'.');
							throw 50000, @ErrorMessage, 1;
						end;
						delete from @PoolJobs where JobID = @JobID;
					end;
				end;
			end;
			commit;
		end try
		begin catch
			if @@trancount > 0
				rollback;
			if cursor_status('local', 'cTasks') >= 0
				close cTasks;
			if cursor_status('local', 'cTasks') > -3
				deallocate cTasks;
			select	@Outcome = 'Failed', @ErrorNumber = error_number(), @ErrorMessage = left(z.fn_GetFullErrorMessage(), 4000);
		end catch;

		insert into @Results(ActionID, Status, ErrorNumber, ErrorMessage)
			values (@PoolActionID, @Outcome, @ErrorNumber, @ErrorMessage);
	end;
	close cPools;
	deallocate cPools;

	if @ActionID is not null
		select	@Status = r.Status from @Results r where r.ActionID = @ActionID;
	if @ReturnResults = 1
		select	ActionID, Status, ErrorNumber, ErrorMessage
		from @Results
		order by ActionID;
end;
