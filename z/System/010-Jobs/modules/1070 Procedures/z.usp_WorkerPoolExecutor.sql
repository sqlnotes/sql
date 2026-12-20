/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/010-Jobs/modules/1070%20Procedures/z.usp_WorkerPoolExecutor.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/010-Jobs/docs/reference/z.usp_WorkerPoolExecutor.md

Claims and executes generated task procedures for an active WorkerPool action.
*/
create or alter procedure z.usp_WorkerPoolExecutor
(
	@ActionID uniqueidentifier,
	@Group nvarchar(20) = null
)
as
begin
	set nocount, xact_abort on;
	set cursor_close_on_commit off;
	if @@trancount > 0 or @@options & 2 = 2
		throw 50000, 'Worker pool execution requires no transaction and implicit transactions off.', 1;
	if @ActionID is null
		return;

	declare	@CleanGroup nvarchar(20) = nullif(trim(@Group), N'');
	if @CleanGroup is not null and @CleanGroup collate Latin1_General_100_BIN2 like N'%[^0-9A-Za-z-]%'
		throw 50000, '@Group may contain only ASCII letters, digits, and hyphens.', 1;

	declare	@TaskProcedurePrefix sysname = N'usp_WorkerPool_' + lower(convert(char(32), convert(binary(16), @ActionID), 2)) + N'_Task_' + isnull(@CleanGroup + N'_', N''),
			@TaskObjectID int, @TaskName sysname, @TaskProcedure nvarchar(262), @DropSql nvarchar(300),
			@SemaphoreName nvarchar(200), @SemaphoreSlot int = 0;

	begin try
		declare cTasks cursor local forward_only static read_only for
			select	p.object_id, p.name
			from sys.procedures p
			where p.schema_id = schema_id(N'z')
				and left(p.name, len(@TaskProcedurePrefix)) collate Latin1_General_100_BIN2 = @TaskProcedurePrefix
				and len(p.name) > len(@TaskProcedurePrefix)
			order by p.name;

		open cTasks;
		fetch next from cTasks into @TaskObjectID, @TaskName;
		while @@fetch_status = 0
		begin
			if z.fn_WorkerPoolIsParentActive(@ActionID) = 0
				break;

			select	@TaskProcedure = N'[z].' + quotename(@TaskName),
					@SemaphoreName = concat(N'z.WorkerPoolTask:', @TaskObjectID),
					@SemaphoreSlot = 0;

			if object_id(@TaskProcedure, N'P') = @TaskObjectID
			begin
				exec @SemaphoreSlot = z.usp_AcquireSemaphore @SemaphoreName = @SemaphoreName, @TotalCount = 1, @LockOwner = 'Session', @LockTimeout = 0;
				if @SemaphoreSlot > 0
				begin
					if z.fn_WorkerPoolIsParentActive(@ActionID) = 0
					begin
						exec z.usp_ReleaseSemaphore @SemaphoreName = @SemaphoreName, @SuppressException = 1, @Slot = @SemaphoreSlot, @LockOwner = 'Session';
						select	@SemaphoreSlot = 0;
						break;
					end;

					if object_id(@TaskProcedure, N'P') = @TaskObjectID
					begin
						begin try
							exec @TaskProcedure;
							if @@trancount > 0
								rollback;
						end try
						begin catch
							if @@trancount > 0
								rollback;
							print z.fn_GetFullErrorMessage();
						end catch;

						if object_id(@TaskProcedure, N'P') = @TaskObjectID
						begin
							begin try
								select	@DropSql = N'drop procedure if exists ' + @TaskProcedure + N';';
								exec(@DropSql);
							end try
							begin catch
								if @@trancount > 0
									rollback;
							end catch;
						end;
					end;
					exec z.usp_ReleaseSemaphore @SemaphoreName = @SemaphoreName, @SuppressException = 1, @Slot = @SemaphoreSlot, @LockOwner = 'Session';
					select	@SemaphoreSlot = 0;
				end;
			end;

			fetch next from cTasks into @TaskObjectID, @TaskName;
		end;
		close cTasks;
		deallocate cTasks;
	end try
	begin catch
		if @@trancount > 0
			rollback;
		if @SemaphoreSlot > 0
			exec z.usp_ReleaseSemaphore @SemaphoreName = @SemaphoreName, @SuppressException = 1,
				@Slot = @SemaphoreSlot, @LockOwner = 'Session';
		throw;
	end catch;
end;
