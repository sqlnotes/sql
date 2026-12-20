/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/010-Jobs/modules/1070%20Procedures/z.usp_WorkerPoolGetNames.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/010-Jobs/docs/reference/z.usp_WorkerPoolGetNames.md

Allocates an ActionID and task procedure prefix and marks the parent request before task creation.
*/
create or alter procedure z.usp_WorkerPoolGetNames
(
	@ActionID uniqueidentifier output,
	@TaskProcedurePrefix sysname output
)
as
begin
	set nocount, xact_abort on;

	declare	@SequenceValue int = next value for z.SeqGeneralID,
			@ParentContext varbinary(128);

	select	@ActionID = convert(uniqueidentifier, convert(binary(16),
				convert(binary(9), sysutcdatetime()) + convert(binary(4), @SequenceValue) + convert(binary(2), @@spid) + 0x00));
	select	@TaskProcedurePrefix = N'usp_WorkerPool_' + lower(convert(char(32), convert(binary(16), @ActionID), 2)) + N'_Task_',
			@ParentContext = z.fn_WorkerPoolParentContext(@ActionID);
	set context_info @ParentContext;
end;
