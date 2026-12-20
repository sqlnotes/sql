/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/modules/1070%20Procedures/z.usp_SyncCleanup.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/docs/reference/z.usp_SyncCleanup.md

Cleans up leftover session semaphore locks, SESSION_CONTEXT, and @@spid-owned Running progress after client cancellation.
*/
create or alter procedure z.usp_SyncCleanup
(
	@ConfigID int = null,
	@ConfigName nvarchar(300) = null
)
as
begin
	set nocount, xact_abort on;

	if @ConfigID is null and nullif(trim(@ConfigName), N'') is not null
	begin
		select @ConfigID = ConfigID
		from z.SyncConfig
		where Name = @ConfigName;
		if @@rowcount = 0
			return;
	end;

	declare @Targets table (ConfigID int not null primary key);
	if @ConfigID is not null
	begin
		insert into @Targets(ConfigID)
			select	@ConfigID
			where applock_mode('public', N'1-z.Sync:' + cast(@ConfigID as nvarchar(20)), 'Session') <> 'NoLock'
				or applock_mode('public', N'z.Semaphore:z.Sync:' + cast(@ConfigID as nvarchar(20)), 'Session') <> 'NoLock';
	end
	else
	begin
		insert into @Targets(ConfigID)
			select	c.ConfigID
			from z.SyncConfig c
			where applock_mode('public', N'1-z.Sync:' + cast(c.ConfigID as nvarchar(20)), 'Session') <> 'NoLock'
				or applock_mode('public', N'z.Semaphore:z.Sync:' + cast(c.ConfigID as nvarchar(20)), 'Session') <> 'NoLock';
	end;

	if not exists (select 1 from @Targets)
		return;

	declare	@TargetConfigID int, @SemaphoreName nvarchar(200), @Marker nvarchar(255),
			@Now datetime2(7) = sysdatetime(),
			@Error nvarchar(max) = N'Sync execution was interrupted and cleaned up on session ' + cast(@@spid as nvarchar(20)) + N'.';

	declare cTargets cursor local fast_forward read_only for
		select ConfigID
		from @Targets
		order by ConfigID;
	open cTargets;
	while 1 = 1
	begin
		fetch next from cTargets into @TargetConfigID;
		if @@fetch_status <> 0
			break;

		if exists (
						select	1
						from z.SyncProgress
						where ConfigID = @TargetConfigID
							and EndDate is null
							and SourceSessionID = @@spid
					)
		begin try
			exec z.usp_UpdateSyncProgress @ConfigID = @TargetConfigID, @Error = @Error, @EndDate = @Now;
		end try
		begin catch
		end catch;

		select	@SemaphoreName = N'z.Sync:' + cast(@TargetConfigID as nvarchar(20)),
				@Marker = N'z.Semaphore:z.Sync:' + cast(@TargetConfigID as nvarchar(20));
		exec z.usp_ReleaseSemaphore @SemaphoreName = @SemaphoreName, @SuppressException = 1, @Slot = 1, @LockOwner = 'Session';
		while applock_mode('public', @Marker, 'Session') <> 'NoLock'
		begin try
			exec sys.sp_releaseapplock @Resource = @Marker, @LockOwner = 'Session';
		end try
		begin catch
			break;
		end catch;
	end;
	close cTargets;
	deallocate cTargets;

	exec sys.sp_set_session_context @key = N'z.Sync.IsInitializationCompleted', @value = null;
end
go
