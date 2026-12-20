/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/010-Jobs/modules/1070%20Procedures/z.usp_WorkerPoolCleanup.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/010-Jobs/docs/reference/z.usp_WorkerPoolCleanup.md

Removes idle temporary jobs and leftover task procedures from abandoned WorkerPool actions.
*/
create or alter procedure z.usp_WorkerPoolCleanup
(
	@ActionID uniqueidentifier = null
)
as
begin
	set nocount, xact_abort on;
	set cursor_close_on_commit off;
	if @@trancount > 0 or @@options & 2 = 2
		throw 50000, 'Worker pool cleanup requires no transaction and implicit transactions off.', 1;

	declare	@TaskNameRoot nvarchar(16) = N'usp_WorkerPool_',
			@ServicePrefix nvarchar(261) = N'z_' + quotename(db_name(), '(') + N'_',
			@JobNameRoot nvarchar(280),
			@ServicePrefixLen int, @JobNameRootLen int, @ActionJobPrefixLen int,
			@PoolActionID uniqueidentifier, @ActionHex char(32), @TaskPrefix sysname, @ActionJobPrefix nvarchar(320),
			@JobID uniqueidentifier, @JobName sysname, @ServiceName nvarchar(255),
			@ObjectID int, @ProcedureName sysname, @QualifiedProcedureName nvarchar(262), @DropSql nvarchar(300),
			@SemaphoreName nvarchar(200), @SemaphoreSlot int = 0;

	select	@JobNameRoot = @ServicePrefix + N'WorkerPool_',
			@ServicePrefixLen = datalength(@ServicePrefix) / 2;
	select	@JobNameRootLen = datalength(@JobNameRoot) / 2,
			@ActionJobPrefixLen = datalength(@JobNameRoot) / 2 + 33;

	declare @Actions table (ActionID uniqueidentifier not null primary key);

	if @ActionID is not null
		insert into @Actions (ActionID)
			values (@ActionID);
	else
		insert into @Actions (ActionID)
			select	distinct c.ActionID
			from (
				select	try_convert(uniqueidentifier, try_convert(binary(16), substring(p.name, len(@TaskNameRoot) + 1, 32), 2)) ActionID,
						substring(p.name, len(@TaskNameRoot) + 1, 32) ActionHex
				from sys.procedures p
				where p.schema_id = schema_id(N'z')
					and left(p.name, len(@TaskNameRoot)) collate Latin1_General_100_BIN2 = @TaskNameRoot
					and substring(p.name, len(@TaskNameRoot) + 33, 6) collate Latin1_General_100_BIN2 = N'_Task_'
					and len(p.name) > len(@TaskNameRoot) + 38
				union all
				select	try_convert(uniqueidentifier, try_convert(binary(16), substring(j.name collate Latin1_General_100_BIN2, @JobNameRootLen + 1, 32), 2)) ActionID,
						substring(j.name collate Latin1_General_100_BIN2, @JobNameRootLen + 1, 32) ActionHex
				from msdb.dbo.sysjobs j
				where left(j.name collate Latin1_General_100_BIN2, @JobNameRootLen) = @JobNameRoot collate Latin1_General_100_BIN2
					and substring(j.name collate Latin1_General_100_BIN2, @JobNameRootLen + 33, 1) = N'_'
					and datalength(j.name) / 2 > @JobNameRootLen + 33
			) c
			where c.ActionID is not null
				and len(c.ActionHex) = 32
				and c.ActionHex collate Latin1_General_100_BIN2 not like N'%[^0-9a-f]%';

	declare cActions cursor local fast_forward for
		select	ActionID
		from @Actions
		order by ActionID;
	open cActions;
	fetch next from cActions into @PoolActionID;
	while @@fetch_status = 0
	begin
		select	@ActionHex = lower(convert(char(32), convert(binary(16), @PoolActionID), 2));
		select	@TaskPrefix = @TaskNameRoot + @ActionHex + N'_Task_',
				@ActionJobPrefix = @JobNameRoot + @ActionHex + N'_';

		if z.fn_WorkerPoolIsParentActive(@PoolActionID) = 0
			and not exists (
								select	1
								from msdb.dbo.sysjobs j
								where left(j.name collate Latin1_General_100_BIN2, @ActionJobPrefixLen) = @ActionJobPrefix collate Latin1_General_100_BIN2
									and z.fn_IsSQLJobRunning(j.job_id) = 1
							)
		begin
			declare cJobs cursor local static read_only for
				select	j.job_id, j.name collate Latin1_General_100_BIN2
				from msdb.dbo.sysjobs j
				where left(j.name collate Latin1_General_100_BIN2, @ActionJobPrefixLen) = @ActionJobPrefix collate Latin1_General_100_BIN2
				order by j.name collate Latin1_General_100_BIN2;
			open cJobs;
			fetch next from cJobs into @JobID, @JobName;
			while @@fetch_status = 0
			begin
				begin try
					if z.fn_IsSQLJobRunning(@JobID) = 0
					begin
						select	@ServiceName = substring(@JobName collate Latin1_General_100_BIN2, @ServicePrefixLen + 1, 128);
						exec z.usp_RemoveServiceJob @Name = @ServiceName;
					end;
				end try
				begin catch
					if @@trancount > 0
						rollback;
				end catch;
				fetch next from cJobs into @JobID, @JobName;
			end;
			close cJobs;
			deallocate cJobs;

			if z.fn_WorkerPoolIsParentActive(@PoolActionID) = 0
				and not exists (
					select	1
					from msdb.dbo.sysjobs j
					where left(j.name collate Latin1_General_100_BIN2, @ActionJobPrefixLen) = @ActionJobPrefix collate Latin1_General_100_BIN2
						and z.fn_IsSQLJobRunning(j.job_id) = 1
				)
			begin
				declare cTasks cursor local static read_only for
					select	p.object_id, p.name
					from sys.procedures p
					where p.schema_id = schema_id(N'z')
						and left(p.name, len(@TaskPrefix)) collate Latin1_General_100_BIN2 = @TaskPrefix
						and len(p.name) > len(@TaskPrefix)
					order by p.name collate Latin1_General_100_BIN2;
				open cTasks;
				fetch next from cTasks into @ObjectID, @ProcedureName;
				while @@fetch_status = 0
				begin
					select	@QualifiedProcedureName = N'[z].' + quotename(@ProcedureName),
							@SemaphoreName = concat(N'z.WorkerPoolTask:', @ObjectID),
							@SemaphoreSlot = 0;
					begin try
						exec @SemaphoreSlot = z.usp_AcquireSemaphore @SemaphoreName = @SemaphoreName, @TotalCount = 1,
							@LockOwner = 'Session', @LockTimeout = 0;
						if @SemaphoreSlot > 0 and object_id(@QualifiedProcedureName, N'P') = @ObjectID
						begin
							select	@DropSql = N'drop procedure if exists ' + @QualifiedProcedureName + N';';
							exec(@DropSql);
						end;
					end try
					begin catch
						if @@trancount > 0
							rollback;
					end catch;
					if @SemaphoreSlot > 0
						exec z.usp_ReleaseSemaphore @SemaphoreName = @SemaphoreName, @SuppressException = 1,
							@Slot = @SemaphoreSlot, @LockOwner = 'Session';
					fetch next from cTasks into @ObjectID, @ProcedureName;
				end;
				close cTasks;
				deallocate cTasks;
			end;
		end;

		fetch next from cActions into @PoolActionID;
	end;
	close cActions;
	deallocate cActions;
end;
