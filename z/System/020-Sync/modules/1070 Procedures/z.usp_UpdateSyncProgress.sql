/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/modules/1070%20Procedures/z.usp_UpdateSyncProgress.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/docs/reference/z.usp_UpdateSyncProgress.md

Upserts z.SyncProgress for run start, batch counters, mid-run parameter checkpoints, completion watermarks, and errors.
*/
create or alter procedure z.usp_UpdateSyncProgress
(
	@ConfigID int,
	@Param3 sql_variant = null,
	@Param4 sql_variant = null,
	@Param5 sql_variant = null,
	@Param6 sql_variant = null,
	@BatchCount int = null,
	@TotalRows bigint = null,
	@StartDate datetime2(7) = null,
	@EndDate datetime2(7) = null,
	@Error nvarchar(max) = null,
	@SourceSessionID int = null,
	@TargetSessionID int = null,
	@HostName nvarchar(128) = null,
	@IsInitializationCompleted bit = null,
	@SaveParameters bit = 0
)
as
begin
	set nocount, xact_abort on;

	declare	@UpdatedAt datetime2(7) = sysdatetime(),
			@Succeeded bit = iif(@EndDate is not null and @Error is null, 1, 0),
			@PersistParameters bit = iif((@EndDate is not null or @SaveParameters = 1) and @Error is null, 1, 0);

	if not exists (select 1 from z.SyncProgress where ConfigID = @ConfigID)
		insert into z.SyncProgress (ConfigID, StartDate, HostName, ApplicationName, LoginName)
			values (@ConfigID, isnull(@StartDate, @UpdatedAt), isnull(@HostName, host_name()), app_name(), system_user);

	if @StartDate is not null
	begin
		update z.SyncProgress
			set StartDate = @StartDate,
				EndDate = null,
				SyncHistoryID = null,
				BatchCount = 0,
				TotalRows = 0,
				SourceSessionID = @SourceSessionID,
				TargetSessionID = @TargetSessionID,
				HostName = isnull(@HostName, host_name()),
				ApplicationName = app_name(),
				LoginName = system_user
		where ConfigID = @ConfigID;
		if @EndDate is null and @Error is null and @BatchCount is null and @TotalRows is null and @IsInitializationCompleted is null and @SaveParameters = 0
			return;
	end;

	-- Built-in watermark filters can return an empty upper bound; preserve their checkpoint after the copy.
	if @PersistParameters = 1
	begin
		declare @FilterName nvarchar(128);
		select @FilterName = f.Name
		from z.SyncConfig c
			inner join z.SyncFilter f on f.FilterID = c.FilterID
		where c.ConfigID = @ConfigID;

		if @FilterName in (N'Identity', N'Field', N'Back5MinuteForward1Hour')
			select @Param4 = isnull(@Param4, @Param3);
		if @FilterName = N'Back5MinuteForward1Hour'
			select @Param6 = isnull(@Param6, @Param5);
	end;

	update z.SyncProgress
		set Param3 = case when @PersistParameters = 1 then @Param3 else Param3 end,
			Param4 = case when @PersistParameters = 1 then @Param4 else Param4 end,
			Param5 = case when @PersistParameters = 1 then @Param5 else Param5 end,
			Param6 = case when @PersistParameters = 1 then @Param6 else Param6 end,
			IsInitializationCompleted = case
				when @Succeeded = 1 and @IsInitializationCompleted is not null then @IsInitializationCompleted
				else IsInitializationCompleted
			end,
			BatchCount = isnull(@BatchCount, BatchCount),
			TotalRows = isnull(@TotalRows, TotalRows),
			EndDate = case
				when @EndDate is not null then @EndDate
				when @Error is not null then @UpdatedAt
				else EndDate
			end,
			FirstErrorDate = case
				when @Succeeded = 1 then null
				when @Error is not null then case when CurrentError is null then @UpdatedAt else isnull(FirstErrorDate, @UpdatedAt) end
				else FirstErrorDate
			end,
			CurrentErrorDate = case
				when @Succeeded = 1 then null
				when @Error is not null then @UpdatedAt
				else CurrentErrorDate
			end,
			CurrentError = case
				when @Succeeded = 1 then null
				when @Error is not null then @Error
				else CurrentError
			end,
			LastError = case
				when @Error is not null then @Error
				else LastError
			end,
			ErrorCount = case
				when @Succeeded = 1 then 0
				when @Error is not null then case when CurrentError is null then 1 else isnull(ErrorCount, 0) + 1 end
				else ErrorCount
			end,
			SourceSessionID = isnull(@SourceSessionID, SourceSessionID),
			TargetSessionID = isnull(@TargetSessionID, TargetSessionID),
			HostName = isnull(@HostName, HostName),
			ApplicationName = app_name(),
			LoginName = system_user
	where ConfigID = @ConfigID;
end
go
