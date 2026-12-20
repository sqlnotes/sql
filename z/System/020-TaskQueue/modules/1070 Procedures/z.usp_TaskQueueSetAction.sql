/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/020-TaskQueue/modules/1070%20Procedures/z.usp_TaskQueueSetAction.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/020-TaskQueue/docs/reference/z.usp_TaskQueueSetAction.md

Sets the audit action and correlation ID. NULL clears the corresponding value;
calling without arguments clears both.
*/
create or alter procedure z.usp_TaskQueueSetAction
(
	@Action nvarchar(64) = null,
	@ActionID uniqueidentifier = null
)
as
begin
	set nocount on;
	exec sys.sp_set_session_context @key = N'z.TaskQueue.Action', @value = @Action;
	exec sys.sp_set_session_context @key = N'z.TaskQueue.ActionID', @value = @ActionID;
end;
