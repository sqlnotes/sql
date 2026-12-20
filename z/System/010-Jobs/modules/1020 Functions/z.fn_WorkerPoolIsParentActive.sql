/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/010-Jobs/modules/1020%20Functions/z.fn_WorkerPoolIsParentActive.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/010-Jobs/docs/reference/z.fn_WorkerPoolIsParentActive.md

Checks whether the parent SQL request for a WorkerPool action is still active.
*/
create or alter function z.fn_WorkerPoolIsParentActive(@ActionID uniqueidentifier)
returns bit
as
begin
	if @ActionID is null
		return 0;

	declare @Prefix varbinary(49) = convert(varbinary(49), 'z.WorkerPool:' + convert(char(36), @ActionID));
	return iif(exists (
		select	1
		from sys.dm_exec_requests r
		where r.context_info = @Prefix
				+ convert(binary(2), r.session_id)
				+ convert(binary(4), r.request_id)
				+ convert(binary(8), r.start_time)
			and datalength(r.context_info) = 63
	), 1, 0);
end;
