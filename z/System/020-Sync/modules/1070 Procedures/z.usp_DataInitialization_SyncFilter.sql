create or alter procedure z.usp_DataInitialization_SyncFilter
as
begin
	set nocount, xact_abort on;
	merge z.SyncFilter with (holdlock) as t
	using (values
			(1, N'RowVersion', N'begin
	set nocount on
	select @ShouldInitialize = 0

	declare @MinActiveRowVersion binary(8) = min_active_rowversion()

	select @MinActiveRowVersion = case when @MinActiveRowVersion = 0x8000000000000000 then 0x7FFFFFFFFFFFFFFF else cast(@MinActiveRowVersion as bigint) - 1 end

	select @Param1 = @Param2
	if @Param1 is null
	begin
		select @ShouldInitialize = 1
	end
	select @Param2 = @MinActiveRowVersion
end'),
			(2, N'ChangeTracking', N'begin
	set nocount on
	select @ShouldInitialize = 0
	declare @MaxValue bigint = cast(isnull(change_tracking_current_version(), 0) as bigint),
			@MinValue bigint = isnull(change_tracking_min_valid_version(object_id(@SourceTable)), 0)

	select @Param1 = @Param2
	if @Param1 is null
	begin
		select @ShouldInitialize = 1
		select @Param2 = @MaxValue
	end
	else
	begin
		select	@Param2 = @MaxValue, @Param1 = case when cast(@Param1 as bigint) >= @MinValue then @Param1 else @MinValue end
	end
end'),
			(3, N'ChangeDataCapture', N'begin
    set nocount on
    declare @MaxValue binary(10), @MinValue binary(10), @CaptureInstance nvarchar(128) = ''SchemaZSync_'' + object_schema_name(object_id(@SourceTable)) + ''_'' + object_name(object_id(@SourceTable))

    select  @ShouldInitialize = 0,
            @MinValue = sys.fn_cdc_increment_lsn(cast(@Param2 as binary(10))),
            @MaxValue = sys.fn_cdc_get_max_lsn()

    select @MinValue = case when start_lsn > @MinValue then start_lsn else @MinValue end
    from cdc.change_tables
    where source_object_id = object_id(@SourceTable)
        and capture_instance = @CaptureInstance
    if @@rowcount = 0
    begin
        raiserror(''Count not find Capture Instance %s on table %s.'', 16, 1, @CaptureInstance, @SourceTable)
        return
    end
    select @Param1 = @MinValue, @Param2 = @MaxValue
    if @Param1 is null
    begin
        select @ShouldInitialize = 1, @Param2 = @MaxValue
    end
    else
    begin
        if @Param1 > @Param2
            select @Param1 = @Param2
    end
end'),
			(4, N'Snapshot', N'begin
	set nocount on
	select @ShouldInitialize = 1
end'),
			(5, N'Identity', N'begin
	set nocount on
	select @ShouldInitialize = 0

	declare @SQL nvarchar(max), @MaxValue sql_variant

	select @SQL = ''select top 1 @Param2 = $identity from '' + @SourceTable + '' order by $identity desc''
	exec sp_executesql @SQL, N''@Param2 sql_variant output'', @MaxValue output

	select @Param1 = @Param2
	if @Param1 is null
	begin
		select @ShouldInitialize = 1
	end
	select @Param2 = @MaxValue
end'),
			(6, N'Field', N'begin
	set nocount on
	select @ShouldInitialize = 0

	declare @SQL nvarchar(max), @MaxValue sql_variant
	select @SQL = ''select top 1 @Param2 = cast('' + @FilterField + '' as sql_variant) from '' + @SourceTable + '' order by '' + @FilterField + '' desc''
	exec sp_executesql @SQL, N''@Param2 sql_variant output'', @MaxValue output

	select @Param1 = @Param2
	if @Param1 is null
	begin
		select @ShouldInitialize = 1
	end
	select @Param2 = @MaxValue
end'),
			(7, N'RealTime', N'begin
	set nocount on
	select @ShouldInitialize = 0
	select @Param2 = cast(sysutcdatetime() as datetime2(7))
end'),
			(8, N'RowVersionAndBigIntDate', N'begin
	set nocount on
	select @ShouldInitialize = 0

	declare @MinActiveRowVersion binary(8), @DateFrom datetime, @DateTo Datetime
	select @MinActiveRowVersion = min_active_rowversion()

	select @MinActiveRowVersion = case when @MinActiveRowVersion = 0x8000000000000000 then 0x7FFFFFFFFFFFFFFF else cast(@MinActiveRowVersion as bigint) - 1 end

	select @Param1 = @Param2, @Param4 = @Param3
	if @Param1 is null
	begin
		select @ShouldInitialize = 1, @Param3 = null, @Param4 = null
	end
	select @Param2 = @MinActiveRowVersion

	if @Param3 is null
	begin
		select	@DateTo = dateadd(hour, 4 + datediff(hour, cast(cast(getdate() as date) as datetime), getdate()), cast(cast(getdate() as date) as datetime))
		select  @DateFrom = dateadd(hour, -1, @DateTo)
	end
	else
	begin
		select @Param4 = @Param3

		select	@DateTo = dateadd(second, x0.seconds % 60, dateadd(minute, cast(x0.seconds / 60 as int), ''1900-01-01''))
		from (select cast(@Param4 as bigint)/268435456 as seconds) x0

		select  @DateFrom =  case when @DateTo <= ''2020-01-01'' then @DateFrom else dateadd(hour, -1, @DateTo) end
	end
	select	@Param3 = datediff_big(second, ''1900-01-01'', @DateFrom) * 268435456,
			@Param4 = datediff_big(second, ''1900-01-01'', @DateTo) * 268435456
end'),
			(9, N'Back5MinuteForward1Hour', N'begin
	set nocount on
	declare @MaxValue datetime, @SQL nvarchar(max)
	select @ShouldInitialize = 0

	select @SQL = ''select top 1 @MaxValue = '' + @FilterField + '' from '' + @SourceTable + '' order by '' + @FilterField + '' desc''
	exec sp_executesql @SQL, N''@MaxValue datetime output'', @MaxValue output

	select @Param1 = @Param2
	if @Param1 is null
	begin
		select @ShouldInitialize = 1
	end
	select @Param2 = @MaxValue
	select	@Param3 = dateadd(minute, -5, cast(@Param1 as datetime)),
			@Param4 = dateadd(hour, 1, cast(@Param2 as datetime))
end'),
			(10, N'Kafka', N'begin
	set nocount on
	select @ShouldInitialize = 0
end')
	) s(FilterID, Name, Script) on t.FilterID = s.FilterID
	when not matched then
		insert (FilterID, Name, Script)
		values (s.FilterID, s.Name, s.Script);
end
go
