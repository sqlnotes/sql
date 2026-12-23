/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/modules/1070%20Procedures/z.usp_SyncRemovePublication.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/docs/reference/z.usp_SyncRemovePublication.md

Removes a Sync publication and all of its child metadata (configs, events, target initialization scripts, progress, and history).
*/
create or alter procedure z.usp_SyncRemovePublication
(
	@PublicationID int = null,
	@PublicationName nvarchar(128) = null
)
as
begin
	set nocount, xact_abort on;

	declare	@CleanPubName nvarchar(128) = nullif(trim(@PublicationName), N'');
	if @PublicationID is null and @CleanPubName is null
		throw 50000, 'Either @PublicationID or @PublicationName must be provided.', 1;

	declare	@InitialTranCount int = @@trancount,
			@ResolvedPubID int, @ResolvedPubName nvarchar(128), @IsRunning bit,
			@PubSemaphoreName nvarchar(200), @SemaphoreName nvarchar(200),
			@LockSlot int, @ConfigID int, @ConfigName nvarchar(300),
			@ErrorMessage nvarchar(2048);

	declare @ConfigIDs table (ConfigID int not null primary key, Name nvarchar(300) not null);

	begin try
		if @InitialTranCount = 0
			begin tran;

		select	@ResolvedPubID = PublicationID,
				@ResolvedPubName = Name
		from z.SyncPublication with (updlock, holdlock)
		where (@PublicationID is not null and PublicationID = @PublicationID)
			or (@PublicationID is null and Name = @CleanPubName);

		if @ResolvedPubID is null
		begin
			if @InitialTranCount = 0
				commit;
			return;
		end;

		insert into @ConfigIDs(ConfigID, Name)
			select	ConfigID, Name
			from z.SyncConfig with (updlock, holdlock)
			where PublicationID = @ResolvedPubID;

		select	@IsRunning = IsRunning
		from z.v_SyncPublication
		where PublicationID = @ResolvedPubID;

		if @IsRunning = 1
		begin
			select	@ErrorMessage = N'Sync publication ' + @ResolvedPubName + N' (PublicationID = ' + cast(@ResolvedPubID as nvarchar(20)) + N') is currently running.';
			throw 50000, @ErrorMessage, 1;
		end;

		select	@PubSemaphoreName = N'z.SyncPublication:' + cast(@ResolvedPubID as nvarchar(20));
		exec @LockSlot = z.usp_AcquireSemaphore @SemaphoreName = @PubSemaphoreName, @TotalCount = 1, @LockOwner = 'Transaction', @LockTimeout = 0;
		if @LockSlot < 1
		begin
			select	@ErrorMessage = N'Sync publication ' + @ResolvedPubName + N' (PublicationID = ' + cast(@ResolvedPubID as nvarchar(20)) + N') is currently running.';
			throw 50000, @ErrorMessage, 1;
		end;

		declare cConfigs cursor local static forward_only read_only for
			select	ConfigID, Name
			from @ConfigIDs
			order by ConfigID asc;
		open cConfigs;
		fetch next from cConfigs into @ConfigID, @ConfigName;
		while @@fetch_status = 0
		begin
			select	@SemaphoreName = N'z.Sync:' + cast(@ConfigID as nvarchar(20));
			exec @LockSlot = z.usp_AcquireSemaphore @SemaphoreName = @SemaphoreName, @TotalCount = 1, @LockOwner = 'Transaction', @LockTimeout = 0;
			if @LockSlot < 1
			begin
				select	@ErrorMessage = N'Sync config ' + @ConfigName + N' (ConfigID = ' + cast(@ConfigID as nvarchar(20)) + N') in publication ' + @ResolvedPubName + N' (PublicationID = ' + cast(@ResolvedPubID as nvarchar(20)) + N') is currently running.';
				throw 50000, @ErrorMessage, 1;
			end;

			fetch next from cConfigs into @ConfigID, @ConfigName;
		end;
		close cConfigs;
		deallocate cConfigs;

		delete from z.SyncSubscriptionInitializationScript
		where PublicationID = @ResolvedPubID;

		delete s
		from z.SyncSubscriptionInitializationScript s
			inner join @ConfigIDs c on c.ConfigID = s.ConfigID;

		delete e
		from z.SyncConfigEvent e
			inner join @ConfigIDs c on c.ConfigID = e.ConfigID;

		delete p
		from z.SyncProgress p
			inner join @ConfigIDs c on c.ConfigID = p.ConfigID;

		delete h
		from z.SyncHistory h
			inner join @ConfigIDs c on c.ConfigID = h.ConfigID;

		delete c
		from z.SyncConfig c
			inner join @ConfigIDs d on d.ConfigID = c.ConfigID;

		delete from z.SyncPublication
		where PublicationID = @ResolvedPubID;

		if @InitialTranCount = 0
			commit;
	end try
	begin catch
		if @InitialTranCount = 0 and @@trancount > 0
			rollback;
		throw;
	end catch;
end
go
