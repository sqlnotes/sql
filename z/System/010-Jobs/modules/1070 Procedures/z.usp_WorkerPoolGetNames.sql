/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/010-Jobs/modules/1070%20Procedures/z.usp_WorkerPoolGetNames.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/010-Jobs/docs/architecture.md

Allocates a task prefix and marks the parent request before task creation.
*/
create or alter procedure z.usp_WorkerPoolGetNames
(
	@ActionID uniqueidentifier output,
	@TaskProcedurePrefix sysname output
)
as
begin
	set nocount, xact_abort on;

	declare	@CreatedAtUTC datetime2(7) = sysutcdatetime(), @SequenceValue int, @ParentContext varbinary(128);

	select	@SequenceValue = next value for z.SeqGeneralID;
	-- Keep the UTC datetime, sequence, and session ID in binary form.
	select	@ActionID = convert(uniqueidentifier, convert(binary(16),
				convert(binary(9), @CreatedAtUTC) + convert(binary(4), @SequenceValue) + convert(binary(2), @@spid) + 0x00));
	select	@TaskProcedurePrefix = N'usp_WorkerPool_' + lower(convert(char(32), convert(binary(16), @ActionID), 2)) + N'_Task_',
			@ParentContext = z.fn_WorkerPoolParentContext(@ActionID);
	set context_info @ParentContext;
end;
