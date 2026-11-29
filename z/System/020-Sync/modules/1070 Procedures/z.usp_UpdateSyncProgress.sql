create or alter procedure z.usp_UpdateSyncProgress
(
	@ConfigID int = null,
	@Param1 sql_variant = null,
	@Param2 sql_variant = null,
	@Param3 sql_variant = null,
	@Param4 sql_variant = null,
	@BatchCount int = null,
	@RowsInBatch int = null,
	@TotalRows bigint = null,
	@StartDate datetime2(7) = null,
	@EndDate datetime2(7) = null,
	@Error varchar(max) = null,
	@SourceSessionID int = null,
	@TargetSessionID int = null,
	@ClientHostName nvarchar(128) = null,
	@ClientHostID int = null,
	@IsInitializationCompleted bit = null
)
as
begin
	set nocount, xact_abort on;

	declare	@UpdatedAt datetime2(7) = sysdatetime(),
			@Succeeded bit = iif(@EndDate is not null and @Error is null, 1, 0);

	if exists (select 1 from z.v_SyncProgress where ConfigID = @ConfigID and NeedInitialization = 0)
		delete z.SyncPublisherInitializationScript where ConfigID = @ConfigID;

	if not exists (select 1 from z.SyncProgress where ConfigID = @ConfigID)
		insert into z.SyncProgress(ConfigID, StartDate, ClientHostName, ClientHostID)
			values(@ConfigID, isnull(@StartDate, @UpdatedAt), isnull(@ClientHostName, host_name()),
				   isnull(@ClientHostID, try_convert(int, host_id())));

	if @StartDate is not null
	begin
		update z.SyncProgress
			set StartDate = @StartDate, EndDate = null,
				SourceSessionID = @SourceSessionID, TargetSessionID = @TargetSessionID,
				ClientHostName = isnull(@ClientHostName, host_name()),
				ClientHostID = isnull(@ClientHostID, try_convert(int, host_id())),
				BatchCount = null, RowsInBatch = null, TotalRows = null
		where ConfigID = @ConfigID;
	end

	-- These built-in filters can return an empty upper bound. Preserve their checkpoint after the copy.
	if @Succeeded = 1 and exists (
		select 1
		from z.SyncConfig c
			inner join z.SyncFilter f on f.FilterID = c.SyncFilterID
		where c.ConfigID = @ConfigID
			and f.Name in (N'Identity', N'Field', N'Back5MinuteForward1Hour')
	)
		select	@Param2 = isnull(@Param2, @Param1), @Param4 = isnull(@Param4, @Param3);

	update z.SyncProgress
		set Param1 = case when @Succeeded = 1 then @Param1 else Param1 end,
			Param2 = case when @Succeeded = 1 then @Param2 else Param2 end,
			Param3 = case when @Succeeded = 1 then @Param3 else Param3 end,
			Param4 = case when @Succeeded = 1 then @Param4 else Param4 end,
			IsInitializationCompleted = case
				when @Succeeded = 1 and @IsInitializationCompleted = 1 then 1
				else IsInitializationCompleted
			end,
			SourceSessionID = isnull(@SourceSessionID, SourceSessionID),
			TargetSessionID = isnull(@TargetSessionID, TargetSessionID),
			ClientHostName = isnull(@ClientHostName, ClientHostName),
			ClientHostID = isnull(@ClientHostID, ClientHostID),
			BatchCount = isnull(@BatchCount, BatchCount), RowsInBatch = isnull(@RowsInBatch, RowsInBatch),
			TotalRows = isnull(@TotalRows, TotalRows),
			EndDate = case when @EndDate is not null then @UpdatedAt else EndDate end,
			SyncHistoryID = null, ApplicationName = app_name(), LoginName = system_user
	where ConfigID = @ConfigID;

	if @Error is not null
	begin
		;with s as (select @ConfigID ConfigID)
		merge z.SyncError as t using s on s.ConfigID = t.ConfigID
		when matched then
			update set t.FirstErrorDate = iif(t.ResolvedDate is null, t.FirstErrorDate, @UpdatedAt),
				t.LastErrorDate = @UpdatedAt, t.ErrorCount = iif(t.ResolvedDate is null, t.ErrorCount + 1, 1),
				t.LastError = @Error, t.ResolvedDate = null
		when not matched then
			insert (ConfigID, FirstErrorDate, LastErrorDate, ErrorCount, LastError)
			values (@ConfigID, @UpdatedAt, @UpdatedAt, 1, @Error);
	end
	else if @Succeeded = 1
	begin
		update z.SyncError
			set ResolvedDate = @UpdatedAt
		where ConfigID = @ConfigID
			and ResolvedDate is null;

		if exists (select 1 from z.SyncProgress where ConfigID = @ConfigID and TotalRows > 0)
		begin
			declare @InsertedHistory table (SyncHistoryID bigint not null);
			insert into z.SyncHistory(ConfigID, FromValue, ToValue, FromValueAdjusted, ToValueAdjusted,
									  BatchCount, TotalRows, StartDate, EndDate, ApplicationName, LoginName)
				output inserted.SyncHistoryID into @InsertedHistory
				select	ConfigID, Param1, Param2, Param3, Param4, BatchCount, TotalRows, StartDate, EndDate, ApplicationName, LoginName
				from z.SyncProgress
				where ConfigID = @ConfigID;
			update z.SyncProgress
				set SyncHistoryID = (select SyncHistoryID from @InsertedHistory)
			where ConfigID = @ConfigID;
		end
	end
end
go
