/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/modules/1070%20Procedures/z.usp_SyncDisableChangeDataCapture.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/docs/reference/z.usp_SyncDisableChangeDataCapture.md

Disables Change Data Capture on a Sync source table.
*/
create or alter procedure z.usp_SyncDisableChangeDataCapture
(
	@DatabaseName nvarchar(128) = null,
	@TableName nvarchar(256),
	@CaptureInstancePrefix nvarchar(256) = N'SchemaZSync',
	@SQL nvarchar(max) = null output,
	@ExecuteSQL bit = 1
)
as
begin
	set nocount, xact_abort on;
	if nullif(trim(@TableName), N'') is null
		throw 50000, 'Table name is required.', 1;

	select @SQL = N'if not exists (select 1 from sys.databases where database_id = db_id() and is_cdc_enabled = 1)
		return;

	declare	@TableName nvarchar(256) = N''' + replace(@TableName, N'''', N'''''') + N''',
			@CaptureInstancePrefix nvarchar(256) = ' + iif(@CaptureInstancePrefix is null, N'null', N'N''' + replace(@CaptureInstancePrefix, N'''', N'''''') + N'''') + N';
	declare	@CaptureInstance nvarchar(256),
			@SchemaName sysname = object_schema_name(object_id(@TableName)),
			@ObjectName sysname = object_name(object_id(@TableName));
	select @CaptureInstance = case when @CaptureInstancePrefix is null then null else isnull(nullif(@CaptureInstancePrefix, N'''') + N''_'', N'''') + @SchemaName + N''_'' + @ObjectName end;
	if @ObjectName is null
	begin
		declare @Msg nvarchar(2048) = N''Invalid table name '' + isnull(@TableName, N''<null>'') + N''.'';
		throw 50000, @Msg, 1;
	end;
	if @CaptureInstance is null and @CaptureInstancePrefix is not null
		throw 50000, ''Invalid capture instance name.'', 1;

	if not exists (select 1 from cdc.change_tables where source_object_id = object_id(@TableName))
		return;
	if @CaptureInstance is null
	begin
		exec sys.sp_cdc_disable_table @source_schema = @SchemaName, @source_name = @ObjectName, @capture_instance = N''all'';
		return;
	end;
	if exists (select 1 from cdc.change_tables where capture_instance = @CaptureInstance)
		exec sys.sp_cdc_disable_table @source_schema = @SchemaName, @source_name = @ObjectName, @capture_instance = @CaptureInstance;';
	if @ExecuteSQL = 1
		exec z.usp_SyncExecuteSQL @DatabaseName = @DatabaseName, @Query = @SQL;
end
go
