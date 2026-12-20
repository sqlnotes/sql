/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/modules/1070%20Procedures/z.usp_SyncExecuteSQL.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/docs/reference/z.usp_SyncExecuteSQL.md

Executes dynamic SQL in the current or a named same-instance database.
*/
create or alter procedure z.usp_SyncExecuteSQL
(
	@DatabaseName sysname = null,
	@Query nvarchar(max)
)
as
begin
	set nocount on;
	declare	@Proc nvarchar(300), @Ret int;
	if @DatabaseName is null
	begin
		exec @Ret = sys.sp_executesql @Query;
		return @Ret;
	end;
	select @Proc = quotename(@DatabaseName) + N'.sys.sp_executesql';
	exec @Ret = @Proc @Query;
	return @Ret;
end
go
