create or alter procedure z.usp_SyncOne
(
	@ConfigID int = null,
	@ConfigName nvarchar(300) = null,
	@RaiseError bit = 1
)
as
begin
	set nocount, xact_abort on;
	if @@trancount > 0
		throw 50000, 'z.usp_SyncOne cannot be executed inside an active transaction.', 1;

	if @ConfigID is null and nullif(trim(@ConfigName), '') is null
		throw 50000, 'Either @ConfigID or @ConfigName must be provided.', 1;

	declare	@PublicationID int, @InitializationScript nvarchar(max), @FilteredScript nvarchar(max),
			@FilterName nvarchar(128), @Param1 sql_variant, @Param2 sql_variant,
			@TargetObject nvarchar(256), @BatchSize int, @InitDeltaIntervalInSecond int,
			@SourceDatabaseName sysname, @TargetDatabaseName sysname,
			@SourceTransactionIsolationLevel varchar(32), @IsRemote bit;

	select	@ConfigID = c.ConfigID, @ConfigName = c.Name, @PublicationID = c.PublicationID,
			@InitializationScript = c.InitializationScript, @FilteredScript = c.FilteredScript,
			@FilterName = f.Name, @Param1 = c.Param1, @Param2 = c.Param2,
			@TargetObject = c.TargetObject, @BatchSize = c.BatchSize, @InitDeltaIntervalInSecond = c.InitDeltaIntervalInSecond,
			@SourceDatabaseName = sc.DatabaseName, @TargetDatabaseName = tc.DatabaseName,
			@SourceTransactionIsolationLevel = pub.SourceTransactionIsolationLevel,
			@IsRemote = iif(sc.ConnectionString is not null or tc.ConnectionString is not null, 1, 0)
	from z.SyncConfig c
		inner join z.SyncFilter f on f.FilterID = c.FilterID
		inner join z.SyncPublication pub on pub.PublicationID = c.PublicationID
		inner join z.SyncConnection sc on sc.ConnectionID = pub.SourceConnectionID
		inner join z.SyncConnection tc on tc.ConnectionID = pub.TargetConnectionID
	where ((@ConfigID is not null and c.ConfigID = @ConfigID) or (@ConfigID is null and c.Name = @ConfigName))
		and c.IsActive = 1
		and pub.IsActive = 1
		and sc.IsActive = 1
		and tc.IsActive = 1;
	if @@rowcount = 0
	begin
		print 'Could not find an active Sync config.';
		return;
	end;
	if @IsRemote = 1
		throw 50000, 'Use the Sync application for a config with a remote source or target connection.', 1;

	declare	@SemaphoreName nvarchar(200) = N'z.Sync:' + cast(@ConfigID as nvarchar(20)),
			@LockSlot int = 0;
	exec @LockSlot = z.usp_AcquireSemaphore @SemaphoreName = @SemaphoreName, @TotalCount = 1, @LockOwner = 'Session', @LockTimeout = 0;
	if @LockSlot < 1
	begin
		print N'Sync config ' + @ConfigName + N' (ConfigID = ' + cast(@ConfigID as nvarchar(20)) + N') is already running.';
		return;
	end;

	if @SourceTransactionIsolationLevel collate Latin1_General_100_CI_AS = 'read uncommitted'
		set transaction isolation level read uncommitted;
	else if @SourceTransactionIsolationLevel collate Latin1_General_100_CI_AS = 'read committed'
		set transaction isolation level read committed;
	else if @SourceTransactionIsolationLevel collate Latin1_General_100_CI_AS = 'repeatable read'
		set transaction isolation level repeatable read;
	else if @SourceTransactionIsolationLevel collate Latin1_General_100_CI_AS = 'serializable'
		set transaction isolation level serializable;
	else if @SourceTransactionIsolationLevel collate Latin1_General_100_CI_AS = 'snapshot'
		set transaction isolation level snapshot;

	declare	@Param3 sql_variant, @Param4 sql_variant, @Param5 sql_variant, @Param6 sql_variant,
			@EvalParam3 sql_variant, @EvalParam4 sql_variant, @EvalParam5 sql_variant, @EvalParam6 sql_variant,
			@EvalIsInitCompleted bit,
			@SessionID int = @@spid, @IsInitializationCompleted bit, @SavedIsInitCompleted bit = 0,
			@CanInterleave bit = iif(@InitDeltaIntervalInSecond > 0 and @InitializationScript is not null and isnull(@BatchSize, 0) > 0 and @FilterName <> N'Snapshot', 1, 0),
			@RanInit bit = 0,
			@SourceTable nvarchar(256) = try_convert(nvarchar(256), @Param1),
			@SourceScript nvarchar(max),
			@Now datetime2(7), @Error nvarchar(max);
	begin try
		select @Now = sysdatetime();
		exec z.usp_UpdateSyncProgress	@ConfigID = @ConfigID, @StartDate = @Now,
										@SourceSessionID = @SessionID, @TargetSessionID = @SessionID;

		if @SourceTable is not null and @FilterName = N'ChangeTracking'
			exec z.usp_SyncEnableChangeTracking @DatabaseName = @SourceDatabaseName, @TableName = @SourceTable;
		else if @SourceTable is not null and @FilterName = N'ChangeDataCapture'
			exec z.usp_SyncEnableChangeDataCapture @DatabaseName = @SourceDatabaseName, @TableName = @SourceTable;

		select	@SavedIsInitCompleted = IsInitializationCompleted,
				@Param3 = Param3, @Param4 = Param4, @Param5 = Param5, @Param6 = Param6
		from z.SyncProgress
		where ConfigID = @ConfigID;

		exec z.usp_SyncEvaluateFilter	@ConfigID = @ConfigID,
										@Param1 = @Param1 output, @Param2 = @Param2 output,
										@Param3 = @EvalParam3 output, @Param4 = @EvalParam4 output,
										@Param5 = @EvalParam5 output, @Param6 = @EvalParam6 output,
										@IsInitializationCompleted = @EvalIsInitCompleted output;

		if @SavedIsInitCompleted = 0 and @Param4 is not null and @CanInterleave = 1
		begin
			select @IsInitializationCompleted = 0;
			exec z.usp_SyncDeployTarget @ConfigID = @ConfigID;
		end
		else
		begin
			select	@Param3 = @EvalParam3, @Param4 = @EvalParam4,
					@Param5 = @EvalParam5, @Param6 = @EvalParam6,
					@IsInitializationCompleted = @EvalIsInitCompleted;
			if @IsInitializationCompleted = 0
			begin
				exec z.usp_SyncDeployTarget @ConfigID = @ConfigID;
				if @CanInterleave = 1 and @Param4 is not null
					exec z.usp_UpdateSyncProgress	@ConfigID = @ConfigID,
													@Param3 = @Param3, @Param4 = @Param4, @Param5 = @Param5, @Param6 = @Param6,
													@SaveParameters = 1;
			end;
		end;

		select	@RanInit = iif(@IsInitializationCompleted = 0 and @InitializationScript is not null, 1, 0),
				@SourceScript = iif(@IsInitializationCompleted = 0 and @InitializationScript is not null, @InitializationScript, @FilteredScript),
				@InitDeltaIntervalInSecond = iif(@IsInitializationCompleted = 0 and @CanInterleave = 1, @InitDeltaIntervalInSecond, 0);

		exec z.usp_SyncCopy	@ConfigID = @ConfigID, @PublicationID = @PublicationID,
							@SourceScript = @SourceScript, @TargetObject = @TargetObject,
							@BatchSize = @BatchSize,
							@Param1 = @Param1 output, @Param2 = @Param2 output, @Param3 = @Param3 output,
							@Param4 = @Param4 output, @Param5 = @Param5 output, @Param6 = @Param6 output,
							@SourceDatabaseName = @SourceDatabaseName, @TargetDatabaseName = @TargetDatabaseName,
							@IsInitializationCompleted = @IsInitializationCompleted output,
							@FilteredScript = @FilteredScript,
							@InitDeltaIntervalInSecond = @InitDeltaIntervalInSecond;

		select @Now = sysdatetime();
		exec z.usp_UpdateSyncProgress	@ConfigID = @ConfigID,
										@Param3 = @Param3, @Param4 = @Param4, @Param5 = @Param5, @Param6 = @Param6,
										@EndDate = @Now, @IsInitializationCompleted = @IsInitializationCompleted;

		if @RanInit = 1 and @IsInitializationCompleted = 1 and @FilterName <> N'Snapshot' and @FilteredScript is not null
		begin
			declare	@DeltaParam1 sql_variant, @DeltaParam2 sql_variant, @DeltaParam3 sql_variant,
					@DeltaParam4 sql_variant, @DeltaParam5 sql_variant, @DeltaParam6 sql_variant,
					@DeltaIsInitCompleted bit;
			select @Now = sysdatetime();
			exec z.usp_UpdateSyncProgress	@ConfigID = @ConfigID, @StartDate = @Now,
											@SourceSessionID = @SessionID, @TargetSessionID = @SessionID;
			exec z.usp_SyncEvaluateFilter	@ConfigID = @ConfigID,
											@Param1 = @DeltaParam1 output, @Param2 = @DeltaParam2 output,
											@Param3 = @DeltaParam3 output, @Param4 = @DeltaParam4 output,
											@Param5 = @DeltaParam5 output, @Param6 = @DeltaParam6 output,
											@IsInitializationCompleted = @DeltaIsInitCompleted output;
			if @DeltaIsInitCompleted = 1
			begin
				exec z.usp_SyncCopy	@ConfigID = @ConfigID, @PublicationID = @PublicationID,
									@SourceScript = @FilteredScript, @TargetObject = @TargetObject,
									@BatchSize = @BatchSize,
									@Param1 = @DeltaParam1 output, @Param2 = @DeltaParam2 output, @Param3 = @DeltaParam3 output,
									@Param4 = @DeltaParam4 output, @Param5 = @DeltaParam5 output, @Param6 = @DeltaParam6 output,
									@SourceDatabaseName = @SourceDatabaseName, @TargetDatabaseName = @TargetDatabaseName,
									@IsInitializationCompleted = @DeltaIsInitCompleted output;
				select @Now = sysdatetime();
				exec z.usp_UpdateSyncProgress	@ConfigID = @ConfigID,
												@Param3 = @DeltaParam3, @Param4 = @DeltaParam4, @Param5 = @DeltaParam5, @Param6 = @DeltaParam6,
												@EndDate = @Now, @IsInitializationCompleted = @DeltaIsInitCompleted;
			end
			else
			begin
				select @Now = sysdatetime();
				exec z.usp_UpdateSyncProgress	@ConfigID = @ConfigID,
												@Param3 = @Param3, @Param4 = @Param4, @Param5 = @Param5, @Param6 = @Param6,
												@EndDate = @Now, @IsInitializationCompleted = @IsInitializationCompleted;
			end;
		end;
		exec z.usp_ReleaseSemaphore @SemaphoreName = @SemaphoreName, @SuppressException = 1, @Slot = @LockSlot, @LockOwner = 'Session';
	end try
	begin catch
		if @@trancount > 0
			rollback;
		set transaction isolation level read committed;
		select @Error = z.fn_GetFullErrorMessage(), @Now = sysdatetime();
		begin try
			exec z.usp_UpdateSyncProgress @ConfigID = @ConfigID, @Error = @Error, @EndDate = @Now;
		end try
		begin catch
		end catch;
		exec z.usp_ReleaseSemaphore @SemaphoreName = @SemaphoreName, @SuppressException = 1, @Slot = @LockSlot, @LockOwner = 'Session';
		if @RaiseError = 1
			throw;
	end catch;
end
go
