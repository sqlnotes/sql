create or alter procedure z.usp_SyncCopy
(
	@ConfigID int,
	@SourceQuery nvarchar(max),
	@TargetTableName nvarchar(256),
	@TargetTableFieldList nvarchar(max) = null,
	@BatchSize int = 10000,
	@FromValue sql_variant = null,
	@FromValueAdjusted sql_variant = null,
	@ToValue sql_variant = null,
	@ToValueAdjusted sql_variant = null,
	@ConvertValueToDateType nvarchar(128) = 'sql_variant',
	@SourceDatabaseName sysname = null,
	@TargetDatabaseName sysname = null
)
as
begin
	set nocount, xact_abort on;

	declare @Target nvarchar(776) = @TargetTableName;
	if @TargetDatabaseName is not null
		set @Target = quotename(@TargetDatabaseName) + N'.' + isnull(quotename(parsename(@TargetTableName, 2)), N'')
						+ N'.' + quotename(parsename(@TargetTableName, 1));

	declare @Procedure nvarchar(300) = quotename(isnull(@SourceDatabaseName, db_name())) + N'.sys.sp_executesql',
			@RangeParameters nvarchar(max) = N'@ConfigID int, @FromValue ' + @ConvertValueToDateType
				+ N', @FromValueAdjusted ' + @ConvertValueToDateType + N', @ToValue ' + @ConvertValueToDateType
				+ N', @ToValueAdjusted ' + @ConvertValueToDateType,
			@OpenSql nvarchar(max) = N'declare @RowCount int;
	exec sys.sp_cursoropen @Handle output, @SourceQuery, 4112, 8193, @RowCount output, @RangeParameters,
				@ConfigID, @FromValue, @FromValueAdjusted, @ToValue, @ToValueAdjusted;',
			@Parameters nvarchar(max) = N'@ConfigID int, @FromValue sql_variant, @FromValueAdjusted sql_variant, @ToValue sql_variant,
				@ToValueAdjusted sql_variant, @BatchSize int, @SourceQuery nvarchar(max),
				@Procedure nvarchar(300), @RangeParameters nvarchar(max), @OpenSql nvarchar(max), @OpenParameters nvarchar(max)';
	declare @OpenParameters nvarchar(max) = N'@Handle int output, @SourceQuery nvarchar(max), @RangeParameters nvarchar(max), '
											+ @RangeParameters;

	-- Open only the source cursor in the source database. Target writes and progress updates keep their own context.
	declare @InsertTarget nvarchar(max) = N'insert into ' + @Target + isnull(N'(' + @TargetTableFieldList + N')', N'');
	declare @SQL nvarchar(max) = N'
declare @F ' + @ConvertValueToDateType + N' = cast(@FromValue as ' + @ConvertValueToDateType + N'),
		@FA ' + @ConvertValueToDateType + N' = cast(@FromValueAdjusted as ' + @ConvertValueToDateType + N'),
		@T ' + @ConvertValueToDateType + N' = cast(@ToValue as ' + @ConvertValueToDateType + N'),
		@TA ' + @ConvertValueToDateType + N' = cast(@ToValueAdjusted as ' + @ConvertValueToDateType + N');
declare @Handle int, @RowsInBatch int, @TotalRows bigint = 0,
		@BatchCount int = 0;
' + @InsertTarget + N'
	exec @Procedure @OpenSql, @OpenParameters, @Handle output, @SourceQuery, @RangeParameters,
					@ConfigID, @F, @FA, @T, @TA;
while (1 = 1)
begin
	' + @InsertTarget + N'
		exec sys.sp_cursorfetch @Handle, 2, 0, @BatchSize;
	set @RowsInBatch = isnull(nullif(@@rowcount, 0), isnull(cast(session_context(N''SyncRowCount'') as int), 0));
	exec sys.sp_set_session_context N''SyncRowCount'', null;
	select @TotalRows += @RowsInBatch, @BatchCount += 1;
	if @RowsInBatch not in (-1, -2)
		exec z.usp_UpdateSyncProgress @ConfigID = @ConfigID, @BatchCount = @BatchCount, @RowsInBatch = @RowsInBatch,
									@TotalRows = @TotalRows;
	if @RowsInBatch < @BatchSize
		break;
end
exec sys.sp_cursorclose @Handle;';
	exec sys.sp_executesql @SQL, @Parameters, @ConfigID, @FromValue, @FromValueAdjusted, @ToValue, @ToValueAdjusted,
							@BatchSize, @SourceQuery, @Procedure, @RangeParameters, @OpenSql, @OpenParameters;
end
go
