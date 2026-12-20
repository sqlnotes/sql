/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/modules/1070%20Procedures/z.usp_SyncEnableChangeDataCapture.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/docs/reference/z.usp_SyncEnableChangeDataCapture.md

Enables Change Data Capture on a database and table with the SchemaZSync prefix.
*/
create or alter procedure z.usp_SyncEnableChangeDataCapture
(
	@DatabaseName nvarchar(128) = null,
	@TableName nvarchar(256),
	@CaptureInstancePrefix nvarchar(256) = N'SchemaZSync',
	@ColumnList nvarchar(max) = null,
	@IndexName nvarchar(128) = null,
	@SQL nvarchar(max) = null output,
	@SQL1 nvarchar(max) = null output,
	@ExecuteSQL bit = 1
)
as
begin
	set nocount, xact_abort on;
	if nullif(trim(@TableName), N'') is null
		throw 50000, 'Table name is required.', 1;

	exec z.usp_SyncEnableChangeDataCaptureOnDB	@DatabaseName = @DatabaseName,
												@SQL = @SQL output, @ExecuteSQL = @ExecuteSQL;
	select @SQL1 = N'declare @TableName nvarchar(256) = N''' + replace(@TableName, N'''', N'''''') + N''',
			@CaptureInstancePrefix nvarchar(256) = ' + iif(@CaptureInstancePrefix is null, N'null', N'N''' + replace(@CaptureInstancePrefix, N'''', N'''''') + N'''') + N';
	declare	@CaptureInstance nvarchar(256),
			@SchemaName sysname = object_schema_name(object_id(@TableName)),
			@ObjectName sysname = object_name(object_id(@TableName));
	select @CaptureInstance = isnull(nullif(@CaptureInstancePrefix, N'''') + N''_'', N'''') + @SchemaName + N''_'' + @ObjectName;
	if @ObjectName is null
	begin
		declare @Msg nvarchar(2048) = N''Invalid table name '' + isnull(@TableName, N''<null>'') + N''.'';
		throw 50000, @Msg, 1;
	end;
	if @CaptureInstance is null
		throw 50000, ''Invalid capture instance name.'', 1;
	if not exists (select 1 from cdc.change_tables where capture_instance = @CaptureInstance)
		exec sys.sp_cdc_enable_table @source_schema = @SchemaName, @source_name = @ObjectName, @capture_instance = @CaptureInstance, @supports_net_changes = 1, @role_name = N''public'', @index_name = ' + case when @IndexName is null then N'null' else N'N' + quotename(@IndexName, '''') end + N', @captured_column_list = ' + iif(@ColumnList is null, N'null', N'N''' + replace(@ColumnList, '''', '''''') + N'''') + N', @filegroup_name = null, @allow_partition_switch = 1;';
	if @ExecuteSQL = 1
		exec z.usp_SyncExecuteSQL @DatabaseName = @DatabaseName, @Query = @SQL1;
end
go
