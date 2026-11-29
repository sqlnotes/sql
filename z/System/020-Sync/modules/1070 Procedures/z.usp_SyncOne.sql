create or alter procedure z.usp_SyncOne (@FriendlyName varchar(128), @RaiseError bit = 1)
as
begin
	set nocount on;

	declare @ConfigID int, @InitializationQuery nvarchar(max), @FilteredQuery nvarchar(max), @FilterName nvarchar(128),
			@TargetObject nvarchar(256), @BatchSize int, @TargetObjectFieldList nvarchar(max),
			@SourceDatabaseName sysname, @TargetDatabaseName sysname, @IsRemote bit;
	select	@ConfigID = c.ConfigID, @InitializationQuery = c.InitializationQuery, @FilteredQuery = c.FilteredQuery,
			@FilterName = f.Name, @TargetObject = c.TargetObject, @BatchSize = c.BatchSize,
			@TargetObjectFieldList = c.TargetObjectFieldList,
			@SourceDatabaseName = sc.DatabaseName, @TargetDatabaseName = tc.DatabaseName,
			@IsRemote = iif(sc.ConnectionString is not null or tc.ConnectionString is not null, 1, 0)
	from z.SyncConfig c
		inner join z.SyncFilter f on f.FilterID = c.SyncFilterID
		left join z.SyncPublication p on p.PublicationID = c.PublicationID
		left join z.SyncConnection sc on sc.ConnectionID = p.SourceConnectionID
		left join z.SyncConnection tc on tc.ConnectionID = p.TargetConnectionID
	where c.Name = @FriendlyName and c.IsActive = 1
		and (c.PublicationID is null or p.IsActive = 1);
	if @ConfigID is null
	begin
		print 'Could not find an active Sync config.';
		return;
	end
	if @IsRemote = 1
		throw 50000, 'Use the Sync application for a config with a remote source or target connection.', 1;

	declare	@Param1 sql_variant, @Param2 sql_variant, @Param3 sql_variant, @Param4 sql_variant, @SessionID int = @@spid,
			@ShouldInitialize bit, @Date datetime2(7), @Error nvarchar(max);
	begin try
		exec z.usp_SyncStart @ConfigID = @ConfigID, @SourceSessionID = @SessionID, @TargetSessionID = @SessionID;
		exec z.usp_SyncEvaluateFilter @ConfigID = @ConfigID, @Param1 = @Param1 output, @Param2 = @Param2 output,
									@Param3 = @Param3 output, @Param4 = @Param4 output,
									@ShouldInitialize = @ShouldInitialize output;

		exec sys.sp_set_session_context N'IsSyncInitialization', @ShouldInitialize;
		declare @SourceQuery nvarchar(max) = iif(@ShouldInitialize = 1, @InitializationQuery, @FilteredQuery),
				@ConvertValueToDateType nvarchar(128) = iif(@FilterName = N'ChangeTracking', N'bigint', N'sql_variant');
		exec z.usp_SyncCopy @ConfigID = @ConfigID, @SourceQuery = @SourceQuery, @TargetTableName = @TargetObject,
							@TargetTableFieldList = @TargetObjectFieldList, @BatchSize = @BatchSize,
							@FromValue = @Param1, @FromValueAdjusted = @Param3, @ToValue = @Param2,
							@ToValueAdjusted = @Param4, @ConvertValueToDateType = @ConvertValueToDateType,
							@SourceDatabaseName = @SourceDatabaseName,
							@TargetDatabaseName = @TargetDatabaseName;
		set @Date = sysdatetime();
		exec z.usp_UpdateSyncProgress @ConfigID = @ConfigID, @Param1 = @Param1, @Param2 = @Param2,
										@Param3 = @Param3, @Param4 = @Param4, @EndDate = @Date,
										@IsInitializationCompleted = 1;
		exec sys.sp_set_session_context N'IsSyncInitialization', null;
	end try
	begin catch
		exec sys.sp_set_session_context N'IsSyncInitialization', null;
		select @Error = error_message(), @Date = sysdatetime();
		exec z.usp_UpdateSyncProgress @ConfigID = @ConfigID, @Error = @Error, @EndDate = @Date;
		if @RaiseError = 1
			throw;
	end catch
end
go
