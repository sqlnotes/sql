/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/010-Jobs/modules/1070%20Procedures/z.usp_WorkerPoolStart.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/010-Jobs/docs/architecture.md#worker-pools

Creates and starts temporary SQL Server Agent worker jobs for an action, waits until they finish, and cleans up.
*/
create or alter procedure z.usp_WorkerPoolStart
(
	@ActionID uniqueidentifier,
	@WorkerCount int
)
as
begin
	set nocount, xact_abort on;
	if @@trancount > 0 or @@options & 2 = 2
		throw 50000, 'Starting a worker pool requires no transaction and implicit transactions off.', 1;
	if @ActionID is null
	begin
		set context_info 0x;
		throw 50000, '@ActionID must not be null.', 1;
	end
	if @WorkerCount is null or @WorkerCount <= 0
	begin
		set context_info 0x;
		throw 50000, '@WorkerCount must be positive.', 1;
	end

	declare	@ActionHex char(32) = lower(convert(char(32), convert(binary(16), @ActionID), 2)),
			@ParentContext varbinary(128) = z.fn_WorkerPoolParentContext(@ActionID),
			@TaskPrefix sysname, @JobNamePrefix nvarchar(60), @ServiceName nvarchar(255), @Command nvarchar(max),
			@TaskCount int, @EffectiveWorkerCount int, @WorkerNumber int = 1, @JobID uniqueidentifier,
			@IdleChecks int = 0;

	select	@TaskPrefix = N'usp_WorkerPool_' + @ActionHex + N'_Task_',
			@JobNamePrefix = N'WorkerPool_' + @ActionHex + N'_';

	select	@TaskCount = count(*)
	from sys.procedures p
	where p.schema_id = schema_id(N'z')
		and left(p.name, len(@TaskPrefix)) collate Latin1_General_100_BIN2 = @TaskPrefix
		and len(p.name) > len(@TaskPrefix);

	if @TaskCount = 0
	begin
		set context_info 0x;
		return;
	end;

	select	@EffectiveWorkerCount = iif(@WorkerCount < @TaskCount, @WorkerCount, @TaskCount);

	declare @Jobs table
	(
		WorkerNumber int not null primary key,
		JobID uniqueidentifier not null
	);

	set context_info @ParentContext;

	begin try
		if @EffectiveWorkerCount = 1
		begin
			exec z.usp_WorkerPoolExecutor @ActionID = @ActionID;
		end
		else
		begin
			if datalength(N'z_' + quotename(db_name(), '(') + N'_' + @JobNamePrefix + convert(nvarchar(11), @EffectiveWorkerCount)) > 256
				throw 50000, 'The database name is too long for unique Agent worker pool job names.', 1;
			if z.fn_IsSQLAgentRunning() <> 1
				throw 50000, 'SQL Server Agent is not running or is not visible to this caller.', 1;

			select	@Command = N'exec z.usp_WorkerPoolExecutor @ActionID = N''' + convert(nvarchar(36), @ActionID) + N''';';
			while @WorkerNumber <= @EffectiveWorkerCount
			begin
				select	@ServiceName = @JobNamePrefix + convert(nvarchar(11), @WorkerNumber), @JobID = null;
				exec z.usp_CreateServiceJob @Name = @ServiceName, @Command = @Command, @Description = N'Temporary Schema Z worker pool job.', 
											@CreateSchedule = 0, @DeleteAfterExecution = 3, @SetJobOwnerToSA = 0, @JobID = @JobID output;
				insert into @Jobs (WorkerNumber, JobID) values (@WorkerNumber, @JobID);
				select	@WorkerNumber += 1;
			end;

			declare cStart cursor local fast_forward for
				select	JobID
				from @Jobs
				order by WorkerNumber;
			open cStart;
			fetch next from cStart into @JobID;
			while @@fetch_status = 0
			begin
				begin try
					exec msdb.dbo.sp_start_job @job_id = @JobID;
				end try
				begin catch
					if @@trancount > 0
						rollback;
				end catch;
				fetch next from cStart into @JobID;
			end;
			close cStart;
			deallocate cStart;

			waitfor delay '00:00:01.000';

			while 1 = 1
			begin
				delete w
				from @Jobs w
				where not exists (select 1 from msdb.dbo.sysjobs j where j.job_id = w.JobID);

				if not exists (select 1 from @Jobs)
					break;

				if exists (select 1 from @Jobs w where z.fn_IsSQLJobRunning(w.JobID) = 1)
					select	@IdleChecks = 0;
				else
				begin
					select	@IdleChecks += 1;
					if @IdleChecks >= 3
						break;
				end;

				waitfor delay '00:00:01';
			end;
		end;

		set context_info 0x;
		exec z.usp_WorkerPoolCleanup @ActionID = @ActionID;
	end try
	begin catch
		if @@trancount > 0
			rollback;
		set context_info 0x;
		begin try
			exec z.usp_WorkerPoolCleanup @ActionID = @ActionID;
		end try
		begin catch
			if @@trancount > 0
				rollback;
		end catch;
		throw;
	end catch;
end;
