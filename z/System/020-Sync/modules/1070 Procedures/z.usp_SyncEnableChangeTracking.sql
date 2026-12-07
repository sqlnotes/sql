create or alter procedure z.usp_SyncEnableChangeTracking
(
	@DatabaseName nvarchar(128) = null,
	@TableName nvarchar(256),
	@SQL nvarchar(max) = null output,
	@SQL1 nvarchar(max) = null output,
	@ExecuteSQL bit = 1
)
as
begin
	set nocount, xact_abort on;
	if nullif(trim(@TableName), N'') is null
		throw 50000, 'Table name is required.', 1;

	exec z.usp_SyncEnableChangeTrackingOnDB	@DatabaseName = @DatabaseName,
											@SQL = @SQL output, @ExecuteSQL = @ExecuteSQL;

	select @SQL1 = N'declare @SQL nvarchar(max), @TableName nvarchar(256) = N''' + replace(@TableName, N'''', N'''''') + N''';
	if not exists (select 1 from sys.change_tracking_tables where object_id = object_id(@TableName))
	begin
		select @SQL = N''alter table '' + quotename(schema_name(schema_id)) + N''.'' + quotename(name) + N'' enable change_tracking;''
		from sys.tables
		where object_id = object_id(@TableName);
		if @@rowcount = 0
		begin
			declare @Msg nvarchar(2048) = N''Could not find table '' + isnull(@TableName, N''<null>'') + N''.'';
			throw 50000, @Msg, 1;
		end;
		exec(@SQL);
	end;';
	if @ExecuteSQL = 1
		exec z.usp_SyncExecuteSQL @DatabaseName = @DatabaseName, @Query = @SQL1;
end
go
