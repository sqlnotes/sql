/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/010-Jobs/modules/1010%20Functions/z.fn_WorkerPoolParentContext.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/010-Jobs/docs/reference/z.fn_WorkerPoolParentContext.md

Formats the WorkerPool marker bound to the calling SQL request for CONTEXT_INFO.
*/
create or alter function z.fn_WorkerPoolParentContext(@ActionID uniqueidentifier)
returns varbinary(128)
as
begin
	return (
		select	convert(varbinary(128), 'z.WorkerPool:' + convert(char(36), @ActionID))
				+ convert(binary(2), r.session_id)
				+ convert(binary(4), r.request_id)
				+ convert(binary(8), r.start_time)
		from sys.dm_exec_requests r
		where r.session_id = @@spid
			and r.request_id = current_request_id()
	);
end;
