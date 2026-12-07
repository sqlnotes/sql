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
