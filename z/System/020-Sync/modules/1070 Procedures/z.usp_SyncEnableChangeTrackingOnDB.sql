/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/modules/1070%20Procedures/z.usp_SyncEnableChangeTrackingOnDB.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/docs/reference/z.usp_SyncEnableChangeTrackingOnDB.md

Enables Change Tracking on a same-instance database.
*/
create or alter procedure z.usp_SyncEnableChangeTrackingOnDB
(
	@DatabaseName nvarchar(128) = null,
	@SQL nvarchar(max) = null output,
	@ExecuteSQL bit = 1
)
as
begin
	set nocount, xact_abort on;
	select @SQL = N'declare @SQL nvarchar(max);
	if not exists (select 1 from sys.change_tracking_databases where database_id = db_id())
	begin
		select @SQL = N''alter database '' + quotename(db_name()) + N'' set change_tracking = on;'';
		if @@trancount > 0
		begin
			print @SQL;
			throw 50000, ''Could not enable change tracking within a transaction on database. Please run the printed query to enable change tracking.'', 1;
		end;
		exec(@SQL);
	end;';
	if @ExecuteSQL = 1
		exec z.usp_SyncExecuteSQL @DatabaseName = @DatabaseName, @Query = @SQL;
end
go
