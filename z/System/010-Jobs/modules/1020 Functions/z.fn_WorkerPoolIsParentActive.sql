/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/010-Jobs/modules/1020%20Functions/z.fn_WorkerPoolIsParentActive.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/010-Jobs/docs/architecture.md

Checks the original active SQL request for a WorkerPool action.
*/
create or alter function z.fn_WorkerPoolIsParentActive(@ActionID uniqueidentifier)
returns bit
as
begin
	return case 
				when exists(
							select	*
							from sys.dm_exec_requests r
								cross apply (values (z.fn_WorkerPoolParentContext(@ActionID))) p(ParentContext)
							where r.context_info = p.ParentContext
								and datalength(r.context_info) = datalength(p.ParentContext)
							) then 1 
				else 0 
			end;
end;
