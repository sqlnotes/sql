/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/modules/1070%20Procedures/z.usp_SyncPublication.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/docs/reference/z.usp_SyncPublication.md

Runs z.usp_SyncOne for all active configs in a Sync publication using separate WorkerPool groups for initialization and incremental tasks.
*/
create or alter procedure z.usp_SyncPublication
(
	@PublicationID int = null,
	@PublicationName nvarchar(128) = null,
	@MaxInitializationTasks int = null,
	@MaxIncrementalTasks int = null,
	@RaiseError bit = 1
)
as
begin
	set nocount, xact_abort on;
	set cursor_close_on_commit off;
	if @@trancount > 0 or @@options & 2 = 2
		throw 50000, 'z.usp_SyncPublication requires no active transaction and implicit transactions off.', 1;

	declare	@CleanPubName nvarchar(128) = nullif(trim(@PublicationName), N'');
	select	@RaiseError = isnull(@RaiseError, 1);

	if @PublicationID is null and @CleanPubName is null
		throw 50000, 'Either @PublicationID or @PublicationName must be provided.', 1;
	if @MaxInitializationTasks is not null and @MaxInitializationTasks <= 0
		throw 50000, '@MaxInitializationTasks must be positive.', 1;
	if @MaxIncrementalTasks is not null and @MaxIncrementalTasks <= 0
		throw 50000, '@MaxIncrementalTasks must be positive.', 1;

	declare	@ResolvedPubID int, @ResolvedPubName nvarchar(128),
			@PubMaxInitTasks int, @PubMaxIncrTasks int,
			@IsActive bit, @IsRemote bit;

	select	@ResolvedPubID = pub.PublicationID,
			@ResolvedPubName = pub.Name,
			@PubMaxInitTasks = pub.MaxInitializationTasks,
			@PubMaxIncrTasks = pub.MaxIncrementalTasks,
			@IsActive = pub.IsActive & sc.IsActive & tc.IsActive,
			@IsRemote = iif(sc.ConnectionString is not null or tc.ConnectionString is not null, 1, 0)
	from z.SyncPublication pub
		inner join z.SyncConnection sc on sc.ConnectionID = pub.SourceConnectionID
		inner join z.SyncConnection tc on tc.ConnectionID = pub.TargetConnectionID
	where (@PublicationID is not null and pub.PublicationID = @PublicationID)
		or (@PublicationID is null and pub.Name = @CleanPubName);

	if @ResolvedPubID is not null and @PublicationID is not null and @CleanPubName is not null and @ResolvedPubName <> @CleanPubName
		throw 50000, '@PublicationID and @PublicationName refer to different publications.', 1;
	if @ResolvedPubID is null or @IsActive = 0
	begin
		print 'Could not find an active Sync publication.';
		return;
	end;
	if @IsRemote = 1
		throw 50000, 'Use the Sync application for a publication with a remote source or target connection.', 1;

	declare	@SemaphoreName nvarchar(200) = N'z.SyncPublication:' + cast(@ResolvedPubID as nvarchar(20)),
			@LockSlot int = 0;
	exec @LockSlot = z.usp_AcquireSemaphore @SemaphoreName = @SemaphoreName, @TotalCount = 1, @LockOwner = 'Session', @LockTimeout = 0;
	if @LockSlot < 1
	begin
		print N'Sync publication ' + @ResolvedPubName + N' (PublicationID = ' + cast(@ResolvedPubID as nvarchar(20)) + N') is already running.';
		return;
	end;

	declare	@ActionID uniqueidentifier, @TaskPrefix sysname, @HasAction bit = 0;
	begin try
		create table #SyncTasks(ConfigID int not null primary key, ConfigName nvarchar(300) not null, IsInitializationCompleted bit not null);

		insert into #SyncTasks (ConfigID, ConfigName, IsInitializationCompleted)
			select	p.ConfigID, p.Name, p.IsInitializationCompleted
			from z.v_SyncProgress p
			where p.PublicationID = @ResolvedPubID
				and p.IsActive = 1;

		declare	@InitCount int, @IncrCount int, @TotalCount int;
		select	@InitCount = isnull(sum(iif(IsInitializationCompleted = 0, 1, 0)), 0),
				@IncrCount = isnull(sum(iif(IsInitializationCompleted = 1, 1, 0)), 0),
				@TotalCount = count(*)
		from #SyncTasks;

		if @TotalCount = 0
		begin
			print 'No active Sync configs found for publication.';
			exec z.usp_ReleaseSemaphore @SemaphoreName = @SemaphoreName, @SuppressException = 1, @Slot = @LockSlot, @LockOwner = 'Session';
			select	@LockSlot = 0;
			return;
		end;

		declare	@EffectiveInitWorkers int = iif(@MaxInitializationTasks is null or @MaxInitializationTasks > @PubMaxInitTasks, @PubMaxInitTasks, @MaxInitializationTasks),
				@EffectiveIncrWorkers int = iif(@MaxIncrementalTasks is null or @MaxIncrementalTasks > @PubMaxIncrTasks, @PubMaxIncrTasks, @MaxIncrementalTasks);
		select	@EffectiveInitWorkers = iif(@InitCount < @EffectiveInitWorkers, @InitCount, @EffectiveInitWorkers),
				@EffectiveIncrWorkers = iif(@IncrCount < @EffectiveIncrWorkers, @IncrCount, @EffectiveIncrWorkers);

		declare	@RunStartTime datetime2(7) = sysdatetime(),
				@ConfigID int, @IsInitCompleted bit;

		if @EffectiveInitWorkers + @EffectiveIncrWorkers = 1
		begin
			declare cSyncConfigs cursor local static forward_only read_only for
				select	ConfigID
				from #SyncTasks
				order by ConfigID;
			open cSyncConfigs;
			fetch next from cSyncConfigs into @ConfigID;
			while @@fetch_status = 0
			begin
				exec z.usp_SyncOne @ConfigID = @ConfigID, @RaiseError = 0;
				fetch next from cSyncConfigs into @ConfigID;
			end;
			close cSyncConfigs;
			deallocate cSyncConfigs;
		end
		else
		begin
			if z.fn_IsSQLAgentRunning() <> 1
				throw 50000, 'SQL Server Agent is not running or is not visible to this caller.', 1;

			exec z.usp_WorkerPoolGetNames	@ActionID = @ActionID output,
											@TaskProcedurePrefix = @TaskPrefix output;
			select	@HasAction = 1;

			declare	@InitOrdinal int = 0, @IncrOrdinal int = 0,
					@TaskName sysname, @TaskDDL nvarchar(max);

			declare cTaskProcs cursor local static forward_only read_only for
				select	ConfigID, IsInitializationCompleted
				from #SyncTasks
				order by IsInitializationCompleted asc, ConfigID asc;
			open cTaskProcs;
			fetch next from cTaskProcs into @ConfigID, @IsInitCompleted;
			while @@fetch_status = 0
			begin
				if @IsInitCompleted = 0
				begin
					select	@InitOrdinal += 1;
					select	@TaskName = @TaskPrefix + N'Init_' + right(N'00000' + convert(nvarchar(10), @InitOrdinal), 5);
				end
				else
				begin
					select	@IncrOrdinal += 1;
					select	@TaskName = @TaskPrefix + N'Incr_' + right(N'00000' + convert(nvarchar(10), @IncrOrdinal), 5);
				end;

				select	@TaskDDL = N'create procedure [z].' + quotename(@TaskName) + N'
as
begin
	set nocount, xact_abort on;
	begin try
		exec z.usp_SyncOne @ConfigID = ' + convert(nvarchar(20), @ConfigID) + N', @RaiseError = 0;
	end try
	begin catch
		if @@trancount > 0
			rollback;
	end catch;
	drop procedure if exists [z].' + quotename(@TaskName) + N';
end;';
				exec(@TaskDDL);
				fetch next from cTaskProcs into @ConfigID, @IsInitCompleted;
			end;
			close cTaskProcs;
			deallocate cTaskProcs;

			if @InitCount > 0
				exec z.usp_WorkerPoolStart	@ActionID = @ActionID, @WorkerCount = @EffectiveInitWorkers,
											@Group = N'Init', @Wait = 0;
			if @IncrCount > 0
				exec z.usp_WorkerPoolStart	@ActionID = @ActionID, @WorkerCount = @EffectiveIncrWorkers,
											@Group = N'Incr', @Wait = 0;

			exec z.usp_WorkerPoolWait @ActionID = @ActionID;
			select	@HasAction = 0;
		end;

		if @RaiseError = 1
		begin
			declare	@FailedCount int = 0, @FirstErrorMessage nvarchar(750), @SummaryError nvarchar(2048);
			;with Failures as
			(
				select	t.ConfigID, t.ConfigName,
						isnull(p.CurrentError, N'Sync worker did not finish cleanly.') ErrorMessage,
						row_number() over (order by isnull(p.CurrentErrorDate, p.StartDate) asc, t.ConfigID asc) RowNum
				from #SyncTasks t
					inner join z.SyncProgress p on p.ConfigID = t.ConfigID
				where (p.CurrentError is not null and p.CurrentErrorDate >= @RunStartTime)
					or (p.StartDate >= @RunStartTime and p.EndDate is null)
			)
			select	@FailedCount = count(*),
					@FirstErrorMessage = max(case when RowNum = 1 then ConfigName + N': ' + left(ErrorMessage, 400) end)
			from Failures;

			if @FailedCount > 0
			begin
				select	@SummaryError = iif(
							@FailedCount = 1,
							N'Sync publication ' + @ResolvedPubName + N' failed for 1 config (' + @FirstErrorMessage + N').',
							concat(N'Sync publication ', @ResolvedPubName, N' failed for ', @FailedCount, N' configs. First failure: ', @FirstErrorMessage)
						);
				throw 50000, @SummaryError, 1;
			end;
		end;

		exec z.usp_ReleaseSemaphore @SemaphoreName = @SemaphoreName, @SuppressException = 1, @Slot = @LockSlot, @LockOwner = 'Session';
		select	@LockSlot = 0;
	end try
	begin catch
		if @@trancount > 0
			rollback;
		if @HasAction = 1
		begin
			set context_info 0x;
			begin try
				exec z.usp_WorkerPoolCleanup @ActionID = @ActionID;
			end try
			begin catch
				if @@trancount > 0
					rollback;
			end catch;
		end;
		if @LockSlot > 0
			exec z.usp_ReleaseSemaphore @SemaphoreName = @SemaphoreName, @SuppressException = 1, @Slot = @LockSlot, @LockOwner = 'Session';
		throw;
	end catch;
end
go
