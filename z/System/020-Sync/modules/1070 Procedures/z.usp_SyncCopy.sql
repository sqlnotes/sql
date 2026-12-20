/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/modules/1070%20Procedures/z.usp_SyncCopy.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/docs/reference/z.usp_SyncCopy.md

Runs lifecycle hooks, sets SESSION_CONTEXT, validates source columns, and copies Sync data in batches or a single batch.
*/
create or alter procedure z.usp_SyncCopy
(
	@ConfigID int,
	@PublicationID int,
	@SourceScript nvarchar(max),
	@TargetObject nvarchar(256),
	@BatchSize int = 1500,
	@Param1 sql_variant = null output,
	@Param2 sql_variant = null output,
	@Param3 sql_variant = null output,
	@Param4 sql_variant = null output,
	@Param5 sql_variant = null output,
	@Param6 sql_variant = null output,
	@SourceDatabaseName sysname = null,
	@TargetDatabaseName sysname = null,
	@IsInitializationCompleted bit = 1 output,
	@FilteredScript nvarchar(max) = null,
	@InitDeltaIntervalInSecond int = 0,
	@BatchCount int = 0 output,
	@TotalRows bigint = 0 output,
	@RunExecutionEvents bit = 1
)
as
begin
	set nocount, xact_abort on;
	select	@IsInitializationCompleted = isnull(@IsInitializationCompleted, 1),
			@InitDeltaIntervalInSecond = isnull(@InitDeltaIntervalInSecond, 0),
			@BatchCount = isnull(@BatchCount, 0),
			@TotalRows = isnull(@TotalRows, 0),
			@RunExecutionEvents = isnull(@RunExecutionEvents, 1);

	declare	@TargetDb sysname = isnull(@TargetDatabaseName, parsename(@TargetObject, 3)),
			@TargetSchema sysname = parsename(@TargetObject, 2),
			@TargetName sysname = parsename(@TargetObject, 1);
	if nullif(trim(@TargetObject), N'') is null or @TargetName is null or parsename(@TargetObject, 4) is not null
		throw 50000, 'Invalid Sync @TargetObject.', 1;

	declare	@Target nvarchar(776) = isnull(quotename(@TargetDb) + N'.', N'')
									+ isnull(quotename(@TargetSchema) + N'.', iif(@TargetDb is not null, N'[dbo].', N''))
									+ quotename(@TargetName);

	declare	@ControllerPreExecutionScript nvarchar(max), @ControllerPreBatchScript nvarchar(max),
			@ControllerPostBatchScript nvarchar(max), @ControllerPostExecutionScript nvarchar(max),
			@SourcePreExecutionScript nvarchar(max), @SourcePreBatchScript nvarchar(max),
			@SourcePostBatchScript nvarchar(max), @SourcePostExecutionScript nvarchar(max),
			@TargetPreExecutionScript nvarchar(max), @TargetPreBatchScript nvarchar(max),
			@TargetPostBatchScript nvarchar(max), @TargetPostExecutionScript nvarchar(max);

	select	@ControllerPreExecutionScript = max(case when ExecutionSide = 'Controller' and EventType = 'PreExecution' then Script end),
			@ControllerPreBatchScript = max(case when ExecutionSide = 'Controller' and EventType = 'PreBatch' then Script end),
			@ControllerPostBatchScript = max(case when ExecutionSide = 'Controller' and EventType = 'PostBatch' then Script end),
			@ControllerPostExecutionScript = max(case when ExecutionSide = 'Controller' and EventType = 'PostExecution' then Script end),
			@SourcePreExecutionScript = max(case when ExecutionSide = 'Source' and EventType = 'PreExecution' then Script end),
			@SourcePreBatchScript = max(case when ExecutionSide = 'Source' and EventType = 'PreBatch' then Script end),
			@SourcePostBatchScript = max(case when ExecutionSide = 'Source' and EventType = 'PostBatch' then Script end),
			@SourcePostExecutionScript = max(case when ExecutionSide = 'Source' and EventType = 'PostExecution' then Script end),
			@TargetPreExecutionScript = max(case when ExecutionSide = 'Target' and EventType = 'PreExecution' then Script end),
			@TargetPreBatchScript = max(case when ExecutionSide = 'Target' and EventType = 'PreBatch' then Script end),
			@TargetPostBatchScript = max(case when ExecutionSide = 'Target' and EventType = 'PostBatch' then Script end),
			@TargetPostExecutionScript = max(case when ExecutionSide = 'Target' and EventType = 'PostExecution' then Script end)
	from z.SyncConfigEvent
	where ConfigID = @ConfigID;

	declare	@Param1Bigint bigint, @Param2Bigint bigint, @Param3Bigint bigint,
			@Param4Bigint bigint, @Param5Bigint bigint, @Param6Bigint bigint,
			@SourceProc nvarchar(300) = quotename(isnull(@SourceDatabaseName, db_name())) + N'.sys.sp_executesql',
			@TargetProc nvarchar(300) = quotename(isnull(@TargetDb, db_name())) + N'.sys.sp_executesql',
			@ScriptParams nvarchar(max) = N'@ConfigID int, @PublicationID int, @IsInitializationCompleted bit output, @Param1 sql_variant output, @Param2 sql_variant output, @Param3 sql_variant output, @Param4 sql_variant output, @Param5 sql_variant output, @Param6 sql_variant output, @Param1Bigint bigint, @Param2Bigint bigint, @Param3Bigint bigint, @Param4Bigint bigint, @Param5Bigint bigint, @Param6Bigint bigint',
			@OpenSql nvarchar(max) = N'declare @ScrollOpt int = 20496, @CcOpt int = 1, @RowCount int;
exec sys.sp_cursoropen @Handle output, @SourceScript, @ScrollOpt output, @CcOpt output, @RowCount output, @ScriptParams,
	@ConfigID, @PublicationID, @IsInitializationCompleted, @Param1, @Param2, @Param3, @Param4, @Param5, @Param6, @Param1Bigint, @Param2Bigint, @Param3Bigint, @Param4Bigint, @Param5Bigint, @Param6Bigint;',
			@FetchSql nvarchar(max) = N'exec @FetchStatus = sys.sp_cursorfetch @Handle, 2, 0, @BatchSize;',
			@OpenParams nvarchar(max) = N'@Handle int output, @SourceScript nvarchar(max), @ScriptParams nvarchar(max), @ConfigID int, @PublicationID int, @IsInitializationCompleted bit, @Param1 sql_variant, @Param2 sql_variant, @Param3 sql_variant, @Param4 sql_variant, @Param5 sql_variant, @Param6 sql_variant, @Param1Bigint bigint, @Param2Bigint bigint, @Param3Bigint bigint, @Param4Bigint bigint, @Param5Bigint bigint, @Param6Bigint bigint';

	select	@Param1Bigint = z.fn_SqlVariantToBigint(@Param1), @Param2Bigint = z.fn_SqlVariantToBigint(@Param2),
			@Param3Bigint = z.fn_SqlVariantToBigint(@Param3), @Param4Bigint = z.fn_SqlVariantToBigint(@Param4),
			@Param5Bigint = z.fn_SqlVariantToBigint(@Param5), @Param6Bigint = z.fn_SqlVariantToBigint(@Param6);

	if @RunExecutionEvents = 1 and @ControllerPreExecutionScript is not null
	begin
		exec sys.sp_executesql	@ControllerPreExecutionScript, @ScriptParams,
								@ConfigID, @PublicationID, @IsInitializationCompleted output,
								@Param1 output, @Param2 output, @Param3 output, @Param4 output, @Param5 output, @Param6 output,
								@Param1Bigint, @Param2Bigint, @Param3Bigint, @Param4Bigint, @Param5Bigint, @Param6Bigint;
		select	@Param1Bigint = z.fn_SqlVariantToBigint(@Param1), @Param2Bigint = z.fn_SqlVariantToBigint(@Param2),
				@Param3Bigint = z.fn_SqlVariantToBigint(@Param3), @Param4Bigint = z.fn_SqlVariantToBigint(@Param4),
				@Param5Bigint = z.fn_SqlVariantToBigint(@Param5), @Param6Bigint = z.fn_SqlVariantToBigint(@Param6);
	end;
	if @RunExecutionEvents = 1 and @SourcePreExecutionScript is not null
	begin
		exec @SourceProc	@SourcePreExecutionScript, @ScriptParams,
							@ConfigID, @PublicationID, @IsInitializationCompleted output,
							@Param1 output, @Param2 output, @Param3 output, @Param4 output, @Param5 output, @Param6 output,
							@Param1Bigint, @Param2Bigint, @Param3Bigint, @Param4Bigint, @Param5Bigint, @Param6Bigint;
		select	@Param1Bigint = z.fn_SqlVariantToBigint(@Param1), @Param2Bigint = z.fn_SqlVariantToBigint(@Param2),
				@Param3Bigint = z.fn_SqlVariantToBigint(@Param3), @Param4Bigint = z.fn_SqlVariantToBigint(@Param4),
				@Param5Bigint = z.fn_SqlVariantToBigint(@Param5), @Param6Bigint = z.fn_SqlVariantToBigint(@Param6);
	end;
	if @RunExecutionEvents = 1 and @TargetPreExecutionScript is not null
	begin
		exec @TargetProc	@TargetPreExecutionScript, @ScriptParams,
							@ConfigID, @PublicationID, @IsInitializationCompleted output,
							@Param1 output, @Param2 output, @Param3 output, @Param4 output, @Param5 output, @Param6 output,
							@Param1Bigint, @Param2Bigint, @Param3Bigint, @Param4Bigint, @Param5Bigint, @Param6Bigint;
		select	@Param1Bigint = z.fn_SqlVariantToBigint(@Param1), @Param2Bigint = z.fn_SqlVariantToBigint(@Param2),
				@Param3Bigint = z.fn_SqlVariantToBigint(@Param3), @Param4Bigint = z.fn_SqlVariantToBigint(@Param4),
				@Param5Bigint = z.fn_SqlVariantToBigint(@Param5), @Param6Bigint = z.fn_SqlVariantToBigint(@Param6);
	end;

	declare @SourceColumns table(ColumnOrdinal int, ColumnName nvarchar(128), IsHidden bit, ErrorNumber int, ErrorMessage nvarchar(2048) );
	insert into @SourceColumns (ColumnOrdinal, ColumnName, IsHidden, ErrorNumber, ErrorMessage)
		exec @SourceProc	N'select column_ordinal, name, is_hidden, error_number, error_message from sys.dm_exec_describe_first_result_set(@SourceScript, @ScriptParams, 0);',
							N'@SourceScript nvarchar(max), @ScriptParams nvarchar(max)',
							@SourceScript = @SourceScript, @ScriptParams = @ScriptParams;

	declare	@DescribeError nvarchar(2048), @DuplicateColumn nvarchar(128), @TargetObjectFieldList nvarchar(max);
	select top (1) @DescribeError = isnull(ErrorMessage, N'Error ' + cast(ErrorNumber as nvarchar(20)))
	from @SourceColumns
	where ErrorNumber is not null
	order by ColumnOrdinal;
	if @DescribeError is not null
	begin
		declare @DescribeMsg nvarchar(2048) = left(N'Failed to determine columns for Sync source script: ' + @DescribeError, 2048);
		throw 50000, @DescribeMsg, 1;
	end;

	delete @SourceColumns where isnull(IsHidden, 0) = 1;
	if not exists (select 1 from @SourceColumns)
		throw 50000, 'Sync source script did not return any columns.', 1;
	if exists (select 1 from @SourceColumns where nullif(ColumnName, N'') is null)
		throw 50000, 'Sync source script contains an unnamed column. Every selected column must have a name.', 1;

	select top (1) @DuplicateColumn = min(ColumnName)
	from @SourceColumns
	group by lower(ColumnName)
	having count(*) > 1;
	if @DuplicateColumn is not null
	begin
		declare @DupMsg nvarchar(2048) = N'Sync source script contains duplicate column name: ' + quotename(@DuplicateColumn) + N'.';
		throw 50000, @DupMsg, 1;
	end;

	select @TargetObjectFieldList = string_agg(cast(quotename(ColumnName) as nvarchar(max)), N',') within group (order by ColumnOrdinal)
	from @SourceColumns;

	declare	@InsertTarget nvarchar(max) = N'insert into ' + @Target + N' (' + @TargetObjectFieldList + N')',
			@OuterParams nvarchar(max) = N'@ConfigID int, @PublicationID int, @IsInitializationCompleted bit output, @Param1 sql_variant output, @Param2 sql_variant output, @Param3 sql_variant output, @Param4 sql_variant output, @Param5 sql_variant output, @Param6 sql_variant output, @Param1Bigint bigint output, @Param2Bigint bigint output, @Param3Bigint bigint output, @Param4Bigint bigint output, @Param5Bigint bigint output, @Param6Bigint bigint output, @BatchSize int, @SourceScript nvarchar(max), @FilteredScript nvarchar(max), @InitDeltaIntervalInSecond int, @TargetObject nvarchar(256), @SourceDatabaseName sysname, @TargetDatabaseName sysname, @BatchCount int output, @TotalRows bigint output, @SourceProc nvarchar(300), @TargetProc nvarchar(300), @ScriptParams nvarchar(max), @OpenSql nvarchar(max), @OpenParams nvarchar(max), @FetchSql nvarchar(max), @ControllerPreBatchScript nvarchar(max), @ControllerPostBatchScript nvarchar(max), @SourcePreBatchScript nvarchar(max), @SourcePostBatchScript nvarchar(max), @TargetPreBatchScript nvarchar(max), @TargetPostBatchScript nvarchar(max)';

	declare @SQL nvarchar(max) = N'
declare	@Handle int, @FetchStatus int, @RowsInBatch int, @LastDeltaAt datetime2(7) = sysdatetime(),
		@DeltaParam1 sql_variant, @DeltaParam2 sql_variant, @DeltaParam3 sql_variant,
		@DeltaParam4 sql_variant, @DeltaParam5 sql_variant, @DeltaParam6 sql_variant, @DeltaDone bit;
begin try
	if isnull(@BatchSize, 0) <= 0
	begin
		if @ControllerPreBatchScript is not null
		begin
			exec sys.sp_executesql @ControllerPreBatchScript, @ScriptParams, @ConfigID, @PublicationID, @IsInitializationCompleted output, @Param1 output, @Param2 output, @Param3 output, @Param4 output, @Param5 output, @Param6 output, @Param1Bigint, @Param2Bigint, @Param3Bigint, @Param4Bigint, @Param5Bigint, @Param6Bigint;
			select @Param1Bigint = z.fn_SqlVariantToBigint(@Param1), @Param2Bigint = z.fn_SqlVariantToBigint(@Param2), @Param3Bigint = z.fn_SqlVariantToBigint(@Param3), @Param4Bigint = z.fn_SqlVariantToBigint(@Param4), @Param5Bigint = z.fn_SqlVariantToBigint(@Param5), @Param6Bigint = z.fn_SqlVariantToBigint(@Param6);
		end;
		if @SourcePreBatchScript is not null
		begin
			exec @SourceProc @SourcePreBatchScript, @ScriptParams, @ConfigID, @PublicationID, @IsInitializationCompleted output, @Param1 output, @Param2 output, @Param3 output, @Param4 output, @Param5 output, @Param6 output, @Param1Bigint, @Param2Bigint, @Param3Bigint, @Param4Bigint, @Param5Bigint, @Param6Bigint;
			select @Param1Bigint = z.fn_SqlVariantToBigint(@Param1), @Param2Bigint = z.fn_SqlVariantToBigint(@Param2), @Param3Bigint = z.fn_SqlVariantToBigint(@Param3), @Param4Bigint = z.fn_SqlVariantToBigint(@Param4), @Param5Bigint = z.fn_SqlVariantToBigint(@Param5), @Param6Bigint = z.fn_SqlVariantToBigint(@Param6);
		end;
		if @TargetPreBatchScript is not null
		begin
			exec @TargetProc @TargetPreBatchScript, @ScriptParams, @ConfigID, @PublicationID, @IsInitializationCompleted output, @Param1 output, @Param2 output, @Param3 output, @Param4 output, @Param5 output, @Param6 output, @Param1Bigint, @Param2Bigint, @Param3Bigint, @Param4Bigint, @Param5Bigint, @Param6Bigint;
			select @Param1Bigint = z.fn_SqlVariantToBigint(@Param1), @Param2Bigint = z.fn_SqlVariantToBigint(@Param2), @Param3Bigint = z.fn_SqlVariantToBigint(@Param3), @Param4Bigint = z.fn_SqlVariantToBigint(@Param4), @Param5Bigint = z.fn_SqlVariantToBigint(@Param5), @Param6Bigint = z.fn_SqlVariantToBigint(@Param6);
		end;
		if @ControllerPreBatchScript is not null or @SourcePreBatchScript is not null or @TargetPreBatchScript is not null
			exec sys.sp_set_session_context @key = N''z.Sync.IsInitializationCompleted'', @value = @IsInitializationCompleted;

		' + @InsertTarget + N'
			exec @SourceProc @SourceScript, @ScriptParams,
				@ConfigID, @PublicationID, @IsInitializationCompleted output, @Param1 output, @Param2 output, @Param3 output, @Param4 output, @Param5 output, @Param6 output, @Param1Bigint, @Param2Bigint, @Param3Bigint, @Param4Bigint, @Param5Bigint, @Param6Bigint;
		select @RowsInBatch = @@rowcount;
		select @Param1Bigint = z.fn_SqlVariantToBigint(@Param1), @Param2Bigint = z.fn_SqlVariantToBigint(@Param2), @Param3Bigint = z.fn_SqlVariantToBigint(@Param3), @Param4Bigint = z.fn_SqlVariantToBigint(@Param4), @Param5Bigint = z.fn_SqlVariantToBigint(@Param5), @Param6Bigint = z.fn_SqlVariantToBigint(@Param6);

		if @RowsInBatch > 0
		begin
			if @TargetPostBatchScript is not null
			begin
				exec @TargetProc @TargetPostBatchScript, @ScriptParams, @ConfigID, @PublicationID, @IsInitializationCompleted output, @Param1 output, @Param2 output, @Param3 output, @Param4 output, @Param5 output, @Param6 output, @Param1Bigint, @Param2Bigint, @Param3Bigint, @Param4Bigint, @Param5Bigint, @Param6Bigint;
				select @Param1Bigint = z.fn_SqlVariantToBigint(@Param1), @Param2Bigint = z.fn_SqlVariantToBigint(@Param2), @Param3Bigint = z.fn_SqlVariantToBigint(@Param3), @Param4Bigint = z.fn_SqlVariantToBigint(@Param4), @Param5Bigint = z.fn_SqlVariantToBigint(@Param5), @Param6Bigint = z.fn_SqlVariantToBigint(@Param6);
			end;
			if @SourcePostBatchScript is not null
			begin
				exec @SourceProc @SourcePostBatchScript, @ScriptParams, @ConfigID, @PublicationID, @IsInitializationCompleted output, @Param1 output, @Param2 output, @Param3 output, @Param4 output, @Param5 output, @Param6 output, @Param1Bigint, @Param2Bigint, @Param3Bigint, @Param4Bigint, @Param5Bigint, @Param6Bigint;
				select @Param1Bigint = z.fn_SqlVariantToBigint(@Param1), @Param2Bigint = z.fn_SqlVariantToBigint(@Param2), @Param3Bigint = z.fn_SqlVariantToBigint(@Param3), @Param4Bigint = z.fn_SqlVariantToBigint(@Param4), @Param5Bigint = z.fn_SqlVariantToBigint(@Param5), @Param6Bigint = z.fn_SqlVariantToBigint(@Param6);
			end;
			if @ControllerPostBatchScript is not null
			begin
				exec sys.sp_executesql @ControllerPostBatchScript, @ScriptParams, @ConfigID, @PublicationID, @IsInitializationCompleted output, @Param1 output, @Param2 output, @Param3 output, @Param4 output, @Param5 output, @Param6 output, @Param1Bigint, @Param2Bigint, @Param3Bigint, @Param4Bigint, @Param5Bigint, @Param6Bigint;
				select @Param1Bigint = z.fn_SqlVariantToBigint(@Param1), @Param2Bigint = z.fn_SqlVariantToBigint(@Param2), @Param3Bigint = z.fn_SqlVariantToBigint(@Param3), @Param4Bigint = z.fn_SqlVariantToBigint(@Param4), @Param5Bigint = z.fn_SqlVariantToBigint(@Param5), @Param6Bigint = z.fn_SqlVariantToBigint(@Param6);
			end;
			select @TotalRows += @RowsInBatch, @BatchCount += 1;
			exec z.usp_UpdateSyncProgress @ConfigID = @ConfigID, @BatchCount = @BatchCount, @TotalRows = @TotalRows;
		end;
	end
	else
	begin
		' + @InsertTarget + N'
			exec @SourceProc @OpenSql, @OpenParams, @Handle output, @SourceScript, @ScriptParams,
				@ConfigID, @PublicationID, @IsInitializationCompleted, @Param1, @Param2, @Param3, @Param4, @Param5, @Param6, @Param1Bigint, @Param2Bigint, @Param3Bigint, @Param4Bigint, @Param5Bigint, @Param6Bigint;
		if isnull(@Handle, 0) <= 0
			throw 50000, ''Failed to open API cursor for Sync source script.'', 1;

		while 1 = 1
		begin
			if @ControllerPreBatchScript is not null
			begin
				exec sys.sp_executesql @ControllerPreBatchScript, @ScriptParams, @ConfigID, @PublicationID, @IsInitializationCompleted output, @Param1 output, @Param2 output, @Param3 output, @Param4 output, @Param5 output, @Param6 output, @Param1Bigint, @Param2Bigint, @Param3Bigint, @Param4Bigint, @Param5Bigint, @Param6Bigint;
				select @Param1Bigint = z.fn_SqlVariantToBigint(@Param1), @Param2Bigint = z.fn_SqlVariantToBigint(@Param2), @Param3Bigint = z.fn_SqlVariantToBigint(@Param3), @Param4Bigint = z.fn_SqlVariantToBigint(@Param4), @Param5Bigint = z.fn_SqlVariantToBigint(@Param5), @Param6Bigint = z.fn_SqlVariantToBigint(@Param6);
			end;
			if @SourcePreBatchScript is not null
			begin
				exec @SourceProc @SourcePreBatchScript, @ScriptParams, @ConfigID, @PublicationID, @IsInitializationCompleted output, @Param1 output, @Param2 output, @Param3 output, @Param4 output, @Param5 output, @Param6 output, @Param1Bigint, @Param2Bigint, @Param3Bigint, @Param4Bigint, @Param5Bigint, @Param6Bigint;
				select @Param1Bigint = z.fn_SqlVariantToBigint(@Param1), @Param2Bigint = z.fn_SqlVariantToBigint(@Param2), @Param3Bigint = z.fn_SqlVariantToBigint(@Param3), @Param4Bigint = z.fn_SqlVariantToBigint(@Param4), @Param5Bigint = z.fn_SqlVariantToBigint(@Param5), @Param6Bigint = z.fn_SqlVariantToBigint(@Param6);
			end;
			if @TargetPreBatchScript is not null
			begin
				exec @TargetProc @TargetPreBatchScript, @ScriptParams, @ConfigID, @PublicationID, @IsInitializationCompleted output, @Param1 output, @Param2 output, @Param3 output, @Param4 output, @Param5 output, @Param6 output, @Param1Bigint, @Param2Bigint, @Param3Bigint, @Param4Bigint, @Param5Bigint, @Param6Bigint;
				select @Param1Bigint = z.fn_SqlVariantToBigint(@Param1), @Param2Bigint = z.fn_SqlVariantToBigint(@Param2), @Param3Bigint = z.fn_SqlVariantToBigint(@Param3), @Param4Bigint = z.fn_SqlVariantToBigint(@Param4), @Param5Bigint = z.fn_SqlVariantToBigint(@Param5), @Param6Bigint = z.fn_SqlVariantToBigint(@Param6);
			end;
			if @ControllerPreBatchScript is not null or @SourcePreBatchScript is not null or @TargetPreBatchScript is not null
				exec sys.sp_set_session_context @key = N''z.Sync.IsInitializationCompleted'', @value = @IsInitializationCompleted;

			' + @InsertTarget + N'
				exec @SourceProc @FetchSql, N''@Handle int, @BatchSize int, @FetchStatus int output'', @Handle, @BatchSize, @FetchStatus output;
			select @RowsInBatch = @@rowcount;

			if @RowsInBatch > 0
			begin
				if @TargetPostBatchScript is not null
				begin
					exec @TargetProc @TargetPostBatchScript, @ScriptParams, @ConfigID, @PublicationID, @IsInitializationCompleted output, @Param1 output, @Param2 output, @Param3 output, @Param4 output, @Param5 output, @Param6 output, @Param1Bigint, @Param2Bigint, @Param3Bigint, @Param4Bigint, @Param5Bigint, @Param6Bigint;
					select @Param1Bigint = z.fn_SqlVariantToBigint(@Param1), @Param2Bigint = z.fn_SqlVariantToBigint(@Param2), @Param3Bigint = z.fn_SqlVariantToBigint(@Param3), @Param4Bigint = z.fn_SqlVariantToBigint(@Param4), @Param5Bigint = z.fn_SqlVariantToBigint(@Param5), @Param6Bigint = z.fn_SqlVariantToBigint(@Param6);
				end;
				if @SourcePostBatchScript is not null
				begin
					exec @SourceProc @SourcePostBatchScript, @ScriptParams, @ConfigID, @PublicationID, @IsInitializationCompleted output, @Param1 output, @Param2 output, @Param3 output, @Param4 output, @Param5 output, @Param6 output, @Param1Bigint, @Param2Bigint, @Param3Bigint, @Param4Bigint, @Param5Bigint, @Param6Bigint;
					select @Param1Bigint = z.fn_SqlVariantToBigint(@Param1), @Param2Bigint = z.fn_SqlVariantToBigint(@Param2), @Param3Bigint = z.fn_SqlVariantToBigint(@Param3), @Param4Bigint = z.fn_SqlVariantToBigint(@Param4), @Param5Bigint = z.fn_SqlVariantToBigint(@Param5), @Param6Bigint = z.fn_SqlVariantToBigint(@Param6);
				end;
				if @ControllerPostBatchScript is not null
				begin
					exec sys.sp_executesql @ControllerPostBatchScript, @ScriptParams, @ConfigID, @PublicationID, @IsInitializationCompleted output, @Param1 output, @Param2 output, @Param3 output, @Param4 output, @Param5 output, @Param6 output, @Param1Bigint, @Param2Bigint, @Param3Bigint, @Param4Bigint, @Param5Bigint, @Param6Bigint;
					select @Param1Bigint = z.fn_SqlVariantToBigint(@Param1), @Param2Bigint = z.fn_SqlVariantToBigint(@Param2), @Param3Bigint = z.fn_SqlVariantToBigint(@Param3), @Param4Bigint = z.fn_SqlVariantToBigint(@Param4), @Param5Bigint = z.fn_SqlVariantToBigint(@Param5), @Param6Bigint = z.fn_SqlVariantToBigint(@Param6);
				end;
				select @TotalRows += @RowsInBatch, @BatchCount += 1;
				exec z.usp_UpdateSyncProgress @ConfigID = @ConfigID, @BatchCount = @BatchCount, @TotalRows = @TotalRows;
			end;

			if @FetchStatus <> 0
			begin
				if (@FetchStatus & 16) <> 0
					select @Handle = null;
				break;
			end;

			if @InitDeltaIntervalInSecond > 0 and @FilteredScript is not null and @IsInitializationCompleted = 0
				and datediff_big(millisecond, @LastDeltaAt, sysdatetime()) >= cast(@InitDeltaIntervalInSecond as bigint) * 1000
			begin
				exec z.usp_SyncEvaluateFilter	@ConfigID = @ConfigID,
												@Param1 = @DeltaParam1 output, @Param2 = @DeltaParam2 output,
												@Param3 = @DeltaParam3 output, @Param4 = @DeltaParam4 output,
												@Param5 = @DeltaParam5 output, @Param6 = @DeltaParam6 output,
												@IsInitializationCompleted = @DeltaDone output,
												@EvaluateAsDelta = 1;
				if @DeltaDone = 1
				begin
					exec z.usp_SyncCopy	@ConfigID = @ConfigID, @PublicationID = @PublicationID,
										@SourceScript = @FilteredScript, @TargetObject = @TargetObject,
										@BatchSize = @BatchSize,
										@Param1 = @DeltaParam1 output, @Param2 = @DeltaParam2 output, @Param3 = @DeltaParam3 output,
										@Param4 = @DeltaParam4 output, @Param5 = @DeltaParam5 output, @Param6 = @DeltaParam6 output,
										@SourceDatabaseName = @SourceDatabaseName, @TargetDatabaseName = @TargetDatabaseName,
										@IsInitializationCompleted = @DeltaDone output,
										@BatchCount = @BatchCount output, @TotalRows = @TotalRows output,
										@RunExecutionEvents = 0;
					exec z.usp_UpdateSyncProgress	@ConfigID = @ConfigID,
													@Param3 = @DeltaParam3, @Param4 = @DeltaParam4, @Param5 = @DeltaParam5, @Param6 = @DeltaParam6,
													@BatchCount = @BatchCount, @TotalRows = @TotalRows,
													@SaveParameters = 1;
					select	@Param3 = @DeltaParam3, @Param4 = @DeltaParam4,
							@Param5 = @DeltaParam5, @Param6 = @DeltaParam6;
					select	@Param3Bigint = z.fn_SqlVariantToBigint(@Param3), @Param4Bigint = z.fn_SqlVariantToBigint(@Param4),
							@Param5Bigint = z.fn_SqlVariantToBigint(@Param5), @Param6Bigint = z.fn_SqlVariantToBigint(@Param6);
				end;
				select @LastDeltaAt = sysdatetime();
			end;
		end;

		if isnull(@Handle, 0) > 0
		begin
			exec sys.sp_cursorclose @Handle;
			select @Handle = null;
		end;
	end;
end try
begin catch
	if isnull(@Handle, 0) > 0
	begin try
		exec sys.sp_cursorclose @Handle;
	end try
	begin catch
	end catch;
	throw;
end catch;';

	declare @PrevIsInitializationCompleted sql_variant = session_context(N'z.Sync.IsInitializationCompleted');
	begin try
		exec sys.sp_set_session_context @key = N'z.Sync.IsInitializationCompleted', @value = @IsInitializationCompleted;
		exec sys.sp_executesql	@SQL, @OuterParams,
								@ConfigID = @ConfigID, @PublicationID = @PublicationID,
								@IsInitializationCompleted = @IsInitializationCompleted output,
								@Param1 = @Param1 output, @Param2 = @Param2 output, @Param3 = @Param3 output,
								@Param4 = @Param4 output, @Param5 = @Param5 output, @Param6 = @Param6 output,
								@Param1Bigint = @Param1Bigint output, @Param2Bigint = @Param2Bigint output, @Param3Bigint = @Param3Bigint output,
								@Param4Bigint = @Param4Bigint output, @Param5Bigint = @Param5Bigint output, @Param6Bigint = @Param6Bigint output,
								@BatchSize = @BatchSize, @SourceScript = @SourceScript,
								@FilteredScript = @FilteredScript, @InitDeltaIntervalInSecond = @InitDeltaIntervalInSecond,
								@TargetObject = @TargetObject, @SourceDatabaseName = @SourceDatabaseName, @TargetDatabaseName = @TargetDatabaseName,
								@BatchCount = @BatchCount output, @TotalRows = @TotalRows output,
								@SourceProc = @SourceProc, @TargetProc = @TargetProc,
								@ScriptParams = @ScriptParams,
								@OpenSql = @OpenSql, @OpenParams = @OpenParams, @FetchSql = @FetchSql,
								@ControllerPreBatchScript = @ControllerPreBatchScript, @ControllerPostBatchScript = @ControllerPostBatchScript,
								@SourcePreBatchScript = @SourcePreBatchScript, @SourcePostBatchScript = @SourcePostBatchScript,
								@TargetPreBatchScript = @TargetPreBatchScript, @TargetPostBatchScript = @TargetPostBatchScript;
		exec sys.sp_set_session_context @key = N'z.Sync.IsInitializationCompleted', @value = @PrevIsInitializationCompleted;
	end try
	begin catch
		begin try
			exec sys.sp_set_session_context @key = N'z.Sync.IsInitializationCompleted', @value = @PrevIsInitializationCompleted;
		end try
		begin catch
		end catch;
		throw;
	end catch;

	if @RunExecutionEvents = 1
	begin
		if @TargetPostExecutionScript is not null
		begin
			exec @TargetProc	@TargetPostExecutionScript, @ScriptParams,
								@ConfigID, @PublicationID, @IsInitializationCompleted output,
								@Param1 output, @Param2 output, @Param3 output, @Param4 output, @Param5 output, @Param6 output,
								@Param1Bigint, @Param2Bigint, @Param3Bigint, @Param4Bigint, @Param5Bigint, @Param6Bigint;
			select	@Param1Bigint = z.fn_SqlVariantToBigint(@Param1), @Param2Bigint = z.fn_SqlVariantToBigint(@Param2),
					@Param3Bigint = z.fn_SqlVariantToBigint(@Param3), @Param4Bigint = z.fn_SqlVariantToBigint(@Param4),
					@Param5Bigint = z.fn_SqlVariantToBigint(@Param5), @Param6Bigint = z.fn_SqlVariantToBigint(@Param6);
		end;
		if @SourcePostExecutionScript is not null
		begin
			exec @SourceProc	@SourcePostExecutionScript, @ScriptParams,
								@ConfigID, @PublicationID, @IsInitializationCompleted output,
								@Param1 output, @Param2 output, @Param3 output, @Param4 output, @Param5 output, @Param6 output,
								@Param1Bigint, @Param2Bigint, @Param3Bigint, @Param4Bigint, @Param5Bigint, @Param6Bigint;
			select	@Param1Bigint = z.fn_SqlVariantToBigint(@Param1), @Param2Bigint = z.fn_SqlVariantToBigint(@Param2),
					@Param3Bigint = z.fn_SqlVariantToBigint(@Param3), @Param4Bigint = z.fn_SqlVariantToBigint(@Param4),
					@Param5Bigint = z.fn_SqlVariantToBigint(@Param5), @Param6Bigint = z.fn_SqlVariantToBigint(@Param6);
		end;
		if @ControllerPostExecutionScript is not null
			exec sys.sp_executesql	@ControllerPostExecutionScript, @ScriptParams,
									@ConfigID, @PublicationID, @IsInitializationCompleted output,
									@Param1 output, @Param2 output, @Param3 output, @Param4 output, @Param5 output, @Param6 output,
									@Param1Bigint, @Param2Bigint, @Param3Bigint, @Param4Bigint, @Param5Bigint, @Param6Bigint;
		else if @IsInitializationCompleted = 0
			select @IsInitializationCompleted = 1;
	end;
end
go
