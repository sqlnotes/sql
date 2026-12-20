/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/030-CopyMoveSwap/modules/1070%20Procedures/z.usp_MoveEnsurePublication.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/030-CopyMoveSwap/docs/reference/z.usp_MoveEnsurePublication.md

Internal helper for z.usp_MoveTablePrepare and z.usp_MoveFileGroupPrepare that resolves
or registers the local same-instance SyncConnection and resolves, validates, reactivates,
or creates the target SyncPublication.
*/
create or alter procedure z.usp_MoveEnsurePublication
(
	@TargetDatabase sysname,
	@CampaignKind nvarchar(30),
	@NormalizedIsolation varchar(32),
	@AutoNamePrefix nvarchar(90),
	@SourceFileGroup nvarchar(128) = null,
	@TargetFileGroup nvarchar(128) = null,
	@PublicationName nvarchar(128) = null output,
	@PublicationID int = null output,
	@ConnectionID int = null output
)
as
begin
	set nocount, xact_abort on;

	declare	@IsLocalHostDb bit = iif(db_id(@TargetDatabase) = db_id(), 1, 0);

	-- 1. Resolve or register the same-instance SyncConnection.
	select	@ConnectionID = null;
	if @IsLocalHostDb = 1
	begin
		declare	@LocalConnActive bit;
		select	@LocalConnActive = IsActive
		from z.SyncConnection with (updlock, holdlock)
		where ConnectionID = 1;
		if @@rowcount = 0
			insert into z.SyncConnection (ConnectionID, Name)
				values (1, N'local');
		else if @LocalConnActive = 0
			throw 50000, 'Local SyncConnection (ConnectionID = 1) is inactive.', 1;
		select	@ConnectionID = 1;
	end
	else
	begin
		select top (1) @ConnectionID = ConnectionID
		from z.SyncConnection with (updlock, holdlock)
		where ConnectionString is null
			and DatabaseName = @TargetDatabase
			and datalength(DatabaseName) = datalength(@TargetDatabase)
			and IsActive = 1
		order by ConnectionID;

		if @ConnectionID is null
		begin
			select	@ConnectionID = isnull(max(ConnectionID), 1) + 1
			from z.SyncConnection with (updlock, holdlock);

			declare	@ConnName nvarchar(128) = null;
			if datalength(@TargetDatabase) = datalength(trim(@TargetDatabase))
				and @TargetDatabase <> N''
				and not exists (select 1 from z.SyncConnection where Name = @TargetDatabase)
				select	@ConnName = @TargetDatabase;
			else
			begin
				declare	@ConnBase nvarchar(100) = isnull(nullif(trim(@TargetDatabase), N''), N'DB');
				select	@ConnName = left(N'Local_' + @ConnBase, 100) + N'_' + cast(@ConnectionID as nvarchar(20));
				while exists (select 1 from z.SyncConnection where Name = @ConnName)
					select	@ConnName = left(N'Local_' + @ConnBase, 90) + N'_' + left(replace(convert(nvarchar(36), newid()), N'-', N''), 32);
			end;

			insert into z.SyncConnection (ConnectionID, Name, DatabaseName, IsActive)
				values (@ConnectionID, @ConnName, @TargetDatabase, 1);
		end;
	end;

	-- 2. Resolve, validate, reactivate (when idle), or create the SyncPublication.
	declare	@ExistingPubID int, @ExistingPubName nvarchar(128), @ExistingPubDesc nvarchar(max),
			@ExistingSourceConnID int, @ExistingTargetConnID int,
			@ExistingIsolation varchar(32), @ExistingPubActive bit;

	if @PublicationID is not null
	begin
		select	@ExistingPubID = PublicationID,
				@ExistingPubName = Name,
				@ExistingPubDesc = Description,
				@ExistingSourceConnID = SourceConnectionID,
				@ExistingTargetConnID = TargetConnectionID,
				@ExistingIsolation = SourceTransactionIsolationLevel,
				@ExistingPubActive = IsActive
		from z.SyncPublication with (updlock, holdlock)
		where PublicationID = @PublicationID;

		if @ExistingPubID is null
			throw 50000, 'Could not find the Sync publication.', 1;
		if @PublicationName is not null and @ExistingPubName <> @PublicationName
			throw 50000, '@PublicationID and @PublicationName refer to different publications.', 1;
	end
	else if @PublicationName is not null
	begin
		select	@ExistingPubID = PublicationID,
				@ExistingPubName = Name,
				@ExistingPubDesc = Description,
				@ExistingSourceConnID = SourceConnectionID,
				@ExistingTargetConnID = TargetConnectionID,
				@ExistingIsolation = SourceTransactionIsolationLevel,
				@ExistingPubActive = IsActive
		from z.SyncPublication with (updlock, holdlock)
		where Name = @PublicationName;
	end;

	if @ExistingPubID is not null
	begin
		select	@PublicationID = @ExistingPubID,
				@PublicationName = @ExistingPubName;

		if @CampaignKind = N'MoveFileGroup'
		begin
			if @ExistingPubDesc is null
				or isjson(@ExistingPubDesc) <> 1
				or json_value(@ExistingPubDesc, N'$.Kind') <> N'MoveFileGroup'
				throw 50000, 'Existing Sync publication is not a MoveFileGroup publication and cannot be reused.', 1;
			if isnull(json_value(@ExistingPubDesc, N'$.SourceFileGroup'), N'') collate Latin1_General_100_BIN2 <> isnull(@SourceFileGroup, N'') collate Latin1_General_100_BIN2
				or isnull(json_value(@ExistingPubDesc, N'$.TargetFileGroup'), N'') collate Latin1_General_100_BIN2 <> isnull(@TargetFileGroup, N'') collate Latin1_General_100_BIN2
				throw 50000, 'Existing MoveFileGroup publication targets different filegroups.', 1;
		end
		else if exists (
							select	1
							from z.SyncConfig c
								inner join z.SyncFilter f on f.FilterID = c.FilterID
								left join z.SyncProgress g on g.ConfigID = c.ConfigID
							where c.PublicationID = @PublicationID
								and (f.Name <> N'ChangeTracking' or isnull(try_convert(nvarchar(50), g.Param5), N'') not in (N'Prepared', N'Swapped', N'Cancelled'))
						)
			throw 50000, 'Existing Sync publication contains non-swap configs and cannot be reused for swap.', 1;

		if @ExistingPubActive = 0
		begin
			if exists (select 1 from z.SyncConfig where PublicationID = @PublicationID and IsActive = 1)
				throw 50000, 'Cannot reuse an inactive Sync publication that still has active configs.', 1;
			if (@ExistingSourceConnID <> @ConnectionID or @ExistingTargetConnID <> @ConnectionID)
				and exists (select 1 from z.SyncConfig where PublicationID = @PublicationID)
				throw 50000, 'Cannot retarget an inactive Sync publication that already has configs to a different database connection.', 1;

			update z.SyncPublication
				set SourceConnectionID = @ConnectionID,
					TargetConnectionID = @ConnectionID,
					SourceTransactionIsolationLevel = @NormalizedIsolation,
					IsActive = 1
			where PublicationID = @PublicationID;
		end
		else
		begin
			if @ExistingSourceConnID <> @ConnectionID or @ExistingTargetConnID <> @ConnectionID
				throw 50000, 'Existing Sync publication targets a different database connection.', 1;
			if @ExistingIsolation collate Latin1_General_100_CI_AS = 'read uncommitted'
				throw 50000, 'Sync publication uses read uncommitted isolation, which is not allowed for swap.', 1;
		end;
	end
	else
	begin
		if @PublicationName is null
			select	@PublicationName = left(@AutoNamePrefix, 90) + N'_' + replace(convert(nvarchar(36), newid()), N'-', N'');

		select	@PublicationID = next value for z.SeqSyncPublication;
		insert into z.SyncPublication(
										PublicationID, Name, SourceConnectionID, SourceTransactionIsolationLevel,
										TargetConnectionID, MaxInitializationTasks, MaxIncrementalTasks,
										SyncIntervalInSecond, IsActive
									)
			values(
					@PublicationID, @PublicationName, @ConnectionID, @NormalizedIsolation,
					@ConnectionID, 3, 3, 0, 1
				);
	end;
end
go
