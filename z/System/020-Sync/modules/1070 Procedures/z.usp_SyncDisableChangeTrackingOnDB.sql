create or alter procedure z.usp_SyncDisableChangeTrackingOnDB
(
	@DatabaseName nvarchar(128) = null,
	@SQL nvarchar(max) = null output,
	@ExecuteSQL bit = 1
)
as
begin
	set nocount, xact_abort on;
	select @SQL = N'declare @SQL nvarchar(max);
	if exists (select 1 from sys.change_tracking_databases where database_id = db_id())
	begin
		declare cTables cursor local fast_forward for
			select N''alter table '' + quotename(object_schema_name(object_id)) + N''.'' + quotename(object_name(object_id)) + N'' disable change_tracking;''
			from sys.change_tracking_tables;
		open cTables;
		fetch next from cTables into @SQL;
		while @@fetch_status = 0
		begin
			exec(@SQL);
			fetch next from cTables into @SQL;
		end;
		close cTables;
		deallocate cTables;
		select @SQL = N''alter database '' + quotename(db_name()) + N'' set change_tracking = off;'';
		exec(@SQL);
	end;';

	if @ExecuteSQL = 1
		exec z.usp_SyncExecuteSQL @DatabaseName = @DatabaseName, @Query = @SQL;
end
go
