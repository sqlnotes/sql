/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/modules/1070%20Procedures/z.usp_DataInitialization_SyncFilter.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/docs/reference/z.usp_DataInitialization_SyncFilter.md

Seeds the ten built-in Sync filter definitions (FilterID 1-10) during System post.
*/
create or alter procedure z.usp_DataInitialization_SyncFilter
as
begin
	set nocount, xact_abort on;
	merge z.SyncFilter with (holdlock) as t
	using (values
			(1, N'RowVersion', N'begin
	set nocount on;
	declare @MinActiveRowVersion binary(8) = min_active_rowversion();
	select @MinActiveRowVersion = case when @MinActiveRowVersion = 0x8000000000000000 then 0x7FFFFFFFFFFFFFFF else cast(@MinActiveRowVersion as bigint) - 1 end;

	select	@Param3 = case when @IsInitializationCompleted = 0 then null else @Param4 end,
			@Param4 = @MinActiveRowVersion;
end'),
			(2, N'ChangeTracking', N'begin
	set nocount on;
	declare	@SourceTable nvarchar(256) = cast(@Param1 as nvarchar(256)),
			@MaxValue bigint = cast(isnull(change_tracking_current_version(), 0) as bigint),
			@MinValue bigint;
	select @MinValue = isnull(change_tracking_min_valid_version(object_id(@SourceTable)), 0);

	if @IsInitializationCompleted = 0
		select @Param3 = null, @Param4 = @MaxValue;
	else
		select	@Param3 = case when cast(@Param4 as bigint) >= @MinValue then @Param4 else @MinValue end,
				@Param4 = @MaxValue;
end'),
			(3, N'ChangeDataCapture', N'begin
	set nocount on;
	declare	@SourceTable nvarchar(256) = cast(@Param1 as nvarchar(256)),
			@SavedMax binary(10) = cast(@Param4 as binary(10)),
			@CdcMax binary(10) = sys.fn_cdc_get_max_lsn(),
			@StartLsn binary(10), @LogEndLsn binary(10), @InitLsn binary(10),
			@MaxValue binary(10), @MinValue binary(10), @CaptureInstance nvarchar(256);
	select @CaptureInstance = N''SchemaZSync_'' + object_schema_name(object_id(@SourceTable)) + N''_'' + object_name(object_id(@SourceTable));

	select @StartLsn = start_lsn
	from cdc.change_tables
	where source_object_id = object_id(@SourceTable)
		and capture_instance = @CaptureInstance;
	if @@rowcount = 0
	begin
		declare @Msg nvarchar(2048) = N''Could not find capture instance '' + isnull(@CaptureInstance, N''<null>'') + N'' on table '' + isnull(@SourceTable, N''<null>'') + N''.'';
		throw 50000, @Msg, 1;
	end;

	if @IsInitializationCompleted = 0 or @SavedMax is null
	begin
		select @LogEndLsn = try_convert(binary(10), N''0x'' + replace(log_end_lsn, N'':'', N''''), 1)
		from sys.dm_db_log_stats(db_id())
		where log_end_lsn is not null;

		select @InitLsn = case when @LogEndLsn > 0x00000000000000000000 then sys.fn_cdc_decrement_lsn(@LogEndLsn) end;
		select	@IsInitializationCompleted = 0,
				@Param3 = null,
				@Param4 = case
							when @InitLsn is not null and (@CdcMax is null or @InitLsn >= @CdcMax) then @InitLsn
							else @CdcMax
						end;
	end
	else
	begin
		select	@MinValue = sys.fn_cdc_increment_lsn(@SavedMax),
				@MaxValue = case when @CdcMax is null or @CdcMax < @SavedMax then @SavedMax else @CdcMax end;
		if @StartLsn > @MinValue
			select @MinValue = @StartLsn;
		select @Param3 = @MinValue, @Param4 = @MaxValue;
	end;
end'),
			(4, N'Snapshot', N'begin
	set nocount on;
	select @IsInitializationCompleted = 0;
end'),
			(5, N'Identity', N'begin
	set nocount on;
	declare	@SourceTable nvarchar(256) = cast(@Param1 as nvarchar(256)),
			@SQL nvarchar(max), @MaxValue sql_variant;
	select @SQL = N''select top 1 @MaxValue = $identity from '' + @SourceTable + N'' order by $identity desc'';
	exec sys.sp_executesql @SQL, N''@MaxValue sql_variant output'', @MaxValue output;

	if @IsInitializationCompleted = 0 or @Param4 is null
		select @IsInitializationCompleted = 0, @Param3 = null, @Param4 = @MaxValue;
	else
		select @Param3 = @Param4, @Param4 = @MaxValue;
end'),
			(6, N'IdentityBack1000Rows', N'begin
	set nocount on;
	declare	@SourceTable nvarchar(256) = cast(@Param1 as nvarchar(256)),
			@SQL nvarchar(max), @MaxValue sql_variant, @LowerBound sql_variant;
	select @SQL = N''select top (1) @MaxValue = $identity from '' + @SourceTable + N'' order by $identity desc'';
	exec sys.sp_executesql @SQL, N''@MaxValue sql_variant output'', @MaxValue output;

	if @IsInitializationCompleted = 0 or @Param4 is null
		select @IsInitializationCompleted = 0, @Param3 = null, @Param4 = @MaxValue;
	else
	begin
		select @SQL = N''select @LowerBound = $identity
			from '' + @SourceTable + N''
			where $identity <= @SavedMax
			order by $identity desc
			offset 1000 rows fetch next 1 rows only'';
		exec sys.sp_executesql @SQL, N''@SavedMax sql_variant, @LowerBound sql_variant output'', @Param4, @LowerBound output;
		select	@Param3 = @LowerBound,
				@Param4 = case when @MaxValue > @Param4 then @MaxValue else @Param4 end;
	end;
end'),
			(7, N'Field', N'begin
	set nocount on;
	declare	@SourceTable nvarchar(256) = cast(@Param1 as nvarchar(256)),
			@FilterField nvarchar(128) = cast(@Param2 as nvarchar(128)),
			@FieldQuoted nvarchar(258), @SQL nvarchar(max), @MaxValue sql_variant;
	select	@FieldQuoted = quotename(isnull(parsename(@FilterField, 1), @FilterField)),
			@SQL = N''select top 1 @MaxValue = cast('' + @FieldQuoted + N'' as sql_variant) from '' + @SourceTable + N'' order by '' + @FieldQuoted + N'' desc'';
	exec sys.sp_executesql @SQL, N''@MaxValue sql_variant output'', @MaxValue output;

	if @IsInitializationCompleted = 0 or @Param4 is null
		select @IsInitializationCompleted = 0, @Param3 = null, @Param4 = @MaxValue;
	else
		select @Param3 = @Param4, @Param4 = @MaxValue;
end'),
			(8, N'RealTime', N'begin
	set nocount on;
	select @IsInitializationCompleted = 1, @Param4 = cast(sysutcdatetime() as datetime2(7));
end'),
			(9, N'RowVersionAndBigIntDate', N'begin
	set nocount on;
	declare	@MinActiveRowVersion binary(8) = min_active_rowversion(),
			@DateFrom datetime, @DateTo datetime;
	select @MinActiveRowVersion = case when @MinActiveRowVersion = 0x8000000000000000 then 0x7FFFFFFFFFFFFFFF else cast(@MinActiveRowVersion as bigint) - 1 end;

	if @IsInitializationCompleted = 0
		select @Param3 = null, @Param5 = null, @Param6 = null;
	else
		select @Param3 = @Param4, @Param6 = @Param5;
	select @Param4 = @MinActiveRowVersion;

	if @Param5 is null
	begin
		select @DateTo = dateadd(hour, 4 + datediff(hour, cast(cast(getdate() as date) as datetime), getdate()), cast(cast(getdate() as date) as datetime));
		select @DateFrom = dateadd(hour, -1, @DateTo);
	end
	else
	begin
		select @DateTo = dateadd(second, x0.seconds % 60, dateadd(minute, cast(x0.seconds / 60 as int), ''1900-01-01''))
		from (select cast(@Param6 as bigint) / 268435456 as seconds) x0;
		select @DateFrom = case when @DateTo <= ''2020-01-01'' then @DateTo else dateadd(hour, -1, @DateTo) end;
	end;
	select	@Param5 = datediff_big(second, ''1900-01-01'', @DateFrom) * 268435456,
			@Param6 = datediff_big(second, ''1900-01-01'', @DateTo) * 268435456;
end'),
			(10, N'Back5MinuteForward1Hour', N'begin
	set nocount on;
	declare	@SourceTable nvarchar(256) = cast(@Param1 as nvarchar(256)),
			@FilterField nvarchar(128) = cast(@Param2 as nvarchar(128)),
			@FieldQuoted nvarchar(258), @MaxValue datetime2(7), @SQL nvarchar(max);
	select @FieldQuoted = quotename(isnull(parsename(@FilterField, 1), @FilterField));

	select @SQL = N''select top 1 @MaxValue = '' + @FieldQuoted + N'' from '' + @SourceTable + N'' order by '' + @FieldQuoted + N'' desc'';
	exec sys.sp_executesql @SQL, N''@MaxValue datetime2(7) output'', @MaxValue output;

	if @IsInitializationCompleted = 0 or @Param4 is null
		select @IsInitializationCompleted = 0, @Param3 = null;
	else
		select @Param3 = @Param4;
	select	@Param4 = @MaxValue,
			@Param5 = dateadd(minute, -5, cast(@Param3 as datetime2(7))),
			@Param6 = dateadd(hour, 1, cast(@Param4 as datetime2(7)));
end')
	) s(FilterID, Name, Script) on t.FilterID = s.FilterID
	when not matched then
		insert (FilterID, Name, Script)
		values (s.FilterID, s.Name, s.Script);
end
go
