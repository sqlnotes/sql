/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/010-Jobs/modules/1010%20Functions/z.fn_WorkerPoolParentContext.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/010-Jobs/docs/architecture.md

Formats the WorkerPool marker for the parent connection's CONTEXT_INFO.
*/
create or alter function z.fn_WorkerPoolParentContext(@ActionID uniqueidentifier)
returns varbinary(128)
as
begin
	return convert(varbinary(128), 'z.WorkerPool:' + convert(char(36), @ActionID));
end;
