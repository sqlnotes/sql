/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/010-Jobs/modules/1070%20Procedures/z.usp_WorkerPoolExecutor.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/010-Jobs/docs/architecture.md

Admits one registered Agent job and scans its action's task procedures.
*/
create or alter procedure z.usp_WorkerPoolExecutor
(
	@ActionID uniqueidentifier,
	@WorkerNumber int
)
as
begin
	set nocount, xact_abort on;
	set transaction isolation level read committed;
	set cursor_close_on_commit off;
	if @@trancount > 0 or @@options & 2 = 2
		throw 50000, 'Worker pool jobs require autocommit and IMPLICIT_TRANSACTIONS OFF.', 1;

	declare	@ActionHex char(32) = lower(convert(char(32), convert(binary(16), @ActionID), 2)),
			@JobID uniqueidentifier, @Description nvarchar(512), @UpdatedDescription nvarchar(512),
			@UpdateResult int, @Admitted bit = 0, @ErrorNumber int,
			@TaskObjectID int, @TaskName sysname, @TaskProcedure nvarchar(262), @DropCommand nvarchar(300),
			@SemaphoreName nvarchar(200), @SemaphoreSlot int = 0, @ReleaseResult int;
	declare	@JobName nvarchar(128) = z.fn_GetServiceJobName(N'WorkerPool_' + @ActionHex + N'_' + convert(nvarchar(11), @WorkerNumber)),
			@TaskProcedurePrefix sysname = N'usp_WorkerPool_' + @ActionHex + N'_Task_';

	begin try
		begin tran;
		-- Use the same Agent row lock as Start when admitting or closing a slot.
		select	@JobID = j.job_id, @Description = j.description
		from msdb.dbo.sysjobs j with (updlock, holdlock)
			cross apply (values (iif(isjson(j.description) = 1, j.description, N'{}'))) d(Description)
		where j.name collate Latin1_General_100_BIN2 = @JobName
			and app_name() collate Latin1_General_100_CI_AS like N'SQLAgent - TSQL JobStep (Job '
				+ convert(nvarchar(34), convert(binary(16), j.job_id), 1) + N' : Step %)'
			and json_value(d.Description, '$.Type') = N'SchemaZWorkerPool'
			and try_convert(int, json_value(d.Description, '$.DatabaseID')) = db_id()
			and try_convert(uniqueidentifier, json_value(d.Description, '$.ActionID')) = @ActionID
			and try_convert(int, json_value(d.Description, '$.WorkerNumber')) = @WorkerNumber
			and try_convert(uniqueidentifier, json_value(d.Description, '$.JobID')) = j.job_id
			and json_value(d.Description, '$.Status') = N'Ready';
		if @JobID is null
		begin
			commit;
			return;
		end;

		select	@Description = json_modify(json_modify(@Description, '$.Status', N'Entered'), '$.EnteredAtUTC',
					convert(nvarchar(27), sysutcdatetime(), 126));
		exec @UpdateResult = msdb.dbo.sp_update_job @job_id = @JobID, @description = @Description;
		if @UpdateResult <> 0
			throw 50000, 'SQL Server Agent did not record worker entry.', 1;
		commit;
		select	@Admitted = 1;

		declare cTasks cursor local forward_only static read_only for
			select	p.object_id, p.name
			from sys.procedures p
			where p.schema_id = schema_id(N'z')
				and p.type = 'P'
				and left(p.name, len(@TaskProcedurePrefix)) collate Latin1_General_100_BIN2 = @TaskProcedurePrefix
				and datalength(p.name) > datalength(@TaskProcedurePrefix)
			order by p.name;
		open cTasks;
		fetch next from cTasks into @TaskObjectID, @TaskName;
		while @@fetch_status = 0
		begin
			select	@SemaphoreName = concat(N'z.WorkerPoolTask:', @TaskObjectID),
					@TaskProcedure = N'[z].' + quotename(@TaskName);
			exec @SemaphoreSlot = z.usp_AcquireSemaphore @SemaphoreName = @SemaphoreName, @TotalCount = 1,
				@LockOwner = 'Session', @LockTimeout = 0;
			if @SemaphoreSlot > 0
			begin
				-- A sibling may have removed this procedure after discovery.
				if object_id(@TaskProcedure, N'P') = @TaskObjectID
				begin
					if z.fn_WorkerPoolIsParentActive(@ActionID) = 1
					begin
						exec @TaskProcedure;
						if @@trancount > 0
							throw 50000, 'A worker pool task left a transaction open.', 1;
					end
					else
					begin
						select	@DropCommand = N'drop procedure ' + @TaskProcedure;
						exec(@DropCommand);
					end;
				end;
				exec @ReleaseResult = z.usp_ReleaseSemaphore @SemaphoreName = @SemaphoreName, @Slot = @SemaphoreSlot, @LockOwner = 'Session';
				if @ReleaseResult < 0
					throw 50000, 'Could not release the worker pool task semaphore.', 1;
				select	@SemaphoreSlot = 0;
			end;
			fetch next from cTasks into @TaskObjectID, @TaskName;
		end;
		close cTasks;
		deallocate cTasks;

		begin tran;
		if exists (select 1 from msdb.dbo.sysjobs j with (updlock, holdlock) where j.job_id = @JobID and j.description = @Description)
		begin
			select	@UpdatedDescription = json_modify(json_modify(@Description, '$.Status', N'Succeeded'), '$.FinishedAtUTC',
						convert(nvarchar(27), sysutcdatetime(), 126));
			exec @UpdateResult = msdb.dbo.sp_update_job @job_id = @JobID, @description = @UpdatedDescription;
			if @UpdateResult <> 0
				throw 50000, 'SQL Server Agent did not record worker completion.', 1;
		end;
		commit;
	end try
	begin catch
		select	@ErrorNumber = error_number();
		if @@trancount > 0
			rollback;

		if @SemaphoreSlot > 0
			exec z.usp_ReleaseSemaphore @SemaphoreName = @SemaphoreName, @SuppressException = 1, @Slot = @SemaphoreSlot, @LockOwner = 'Session';

		if @Admitted = 1
		begin try
			begin tran;
			if exists (select 1 from msdb.dbo.sysjobs j with (updlock, holdlock) where j.job_id = @JobID and j.description = @Description)
			begin
				select	@UpdatedDescription = json_modify(
							json_modify(json_modify(@Description, '$.Status', N'Failed'), '$.FinishedAtUTC', convert(nvarchar(27), sysutcdatetime(), 126)),
							'$.ErrorNumber', @ErrorNumber);
				exec msdb.dbo.sp_update_job @job_id = @JobID, @description = @UpdatedDescription;
			end;
			commit;
		end try
		begin catch
			if @@trancount > 0
				rollback;
			-- Preserve the original error for Agent history.
		end catch;
		throw;
	end catch;
end;
