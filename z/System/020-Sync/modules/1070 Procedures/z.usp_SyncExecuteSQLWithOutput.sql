/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/modules/1070%20Procedures/z.usp_SyncExecuteSQLWithOutput.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/docs/reference/z.usp_SyncExecuteSQLWithOutput.md

Executes dynamic SQL in the current or a named same-instance database with up to two nvarchar(max) outputs.
*/
create or alter procedure z.usp_SyncExecuteSQLWithOutput
(
	@DatabaseName sysname = null,
	@Query nvarchar(max),
	@Output1 nvarchar(max) = null output,
	@Output2 nvarchar(max) = null output
)
as
begin
	set nocount on;
	declare	@Proc nvarchar(300), @Ret int;
	if @DatabaseName is null
	begin
		exec @Ret = sys.sp_executesql @Query, N'@Output1 nvarchar(max) output, @Output2 nvarchar(max) output', @Output1 output, @Output2 output;
		return @Ret;
	end;
	select @Proc = quotename(@DatabaseName) + N'.sys.sp_executesql';
	exec @Ret = @Proc @Query, N'@Output1 nvarchar(max) output, @Output2 nvarchar(max) output', @Output1 output, @Output2 output;
	return @Ret;
end
go
