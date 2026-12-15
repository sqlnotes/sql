/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/030-Swap/modules/1070%20Procedures/z.usp_SwapTableCleanup.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/030-Swap/docs/readme.md#zusp_swaptablecleanup

Cleans up temporary Sync interface views/triggers, unswapped shadow tables, and (when
@DropBackupTable = 1) retained post-cutover backup tables within a caller-initiated
transaction, disabling targeted Sync configs (marking unswapped configs Cancelled) and
disabling the publication when targeting the whole publication or when no active configs
remain. Does not delete publication/config rows or disable Change Tracking or CDC.
*/
create or alter procedure z.usp_SwapTableCleanup
(
	@PublicationID int = null,
	@PublicationName nvarchar(128) = null,
	@TableName nvarchar(max) = null,
	@ConfigID int = null,
	@DropBackupTable bit = 0,
	@ShowPlan bit = 0
)
as
begin
	set nocount, xact_abort on;
	declare	@IsShowPlan bit = isnull(@ShowPlan, 0),
			@IsDropBackup bit = isnull(@DropBackupTable, 0);

	if @IsShowPlan = 0 and @@trancount = 0
		throw 50000, 'z.usp_SwapTableCleanup must be executed within an active transaction.', 1;

	declare	@CleanPubName nvarchar(128) = nullif(trim(@PublicationName), N''),
			@CleanTableName nvarchar(max) = nullif(trim(@TableName), N''),
			@IsWholePublication bit = 0;

	if @PublicationID is null and @CleanPubName is null and @CleanTableName is null and @ConfigID is null
		throw 50000, 'Specify @PublicationID, @PublicationName, @ConfigID, or @TableName.', 1;

	if @CleanTableName is not null
		and (
				parsename(@CleanTableName, 3) is not null
				or parsename(@CleanTableName, 4) is not null
				or parsename(@CleanTableName, 1) is null
			)
		throw 50000, '@TableName must be a valid one- or two-part table name.', 1;

	if @ConfigID is null and @CleanTableName is null
		select	@IsWholePublication = 1;

	create table #CleanupConfigs(
									ConfigID int not null primary key, PublicationID int not null, TargetDatabase sysname not null,
									IsRemote bit not null, FilterName nvarchar(128) not null, ConfigActive bit not null,
									SourceParam1 nvarchar(520) not null, ReplacementParam2 nvarchar(520), TargetObject nvarchar(256) not null,
									LifecycleState nvarchar(50), BackupParam6 nvarchar(520),
									InterfaceQuoted nvarchar(520), ReplacementQuoted nvarchar(520), BackupQuoted nvarchar(520),
									InterfaceExists bit not null default (0), ReplacementExists bit not null default (0), BackupExists bit not null default (0),
									SourceExists bit not null default (1), MatchesTable bit not null default (0)
								);
	create table #CleanupPubs (PublicationID int not null primary key, IsActive bit not null);

	if @ConfigID is not null
	begin
		insert into #CleanupConfigs(
										ConfigID, PublicationID, TargetDatabase, IsRemote, FilterName, ConfigActive,
										SourceParam1, ReplacementParam2, TargetObject, LifecycleState, BackupParam6
									)
			select	c.ConfigID, c.PublicationID, isnull(sc.DatabaseName, db_name()),
					iif(sc.ConnectionString is not null or tc.ConnectionString is not null or pub.SourceConnectionID <> pub.TargetConnectionID, 1, 0),
					f.Name, c.IsActive,
					isnull(try_convert(nvarchar(520), c.Param1), N''),
					try_convert(nvarchar(520), c.Param2),
					c.TargetObject,
					try_convert(nvarchar(50), g.Param5),
					try_convert(nvarchar(520), g.Param6)
			from z.SyncConfig c
				inner join z.SyncFilter f on f.FilterID = c.FilterID
				inner join z.SyncPublication pub on pub.PublicationID = c.PublicationID
				inner join z.SyncConnection sc on sc.ConnectionID = pub.SourceConnectionID
				inner join z.SyncConnection tc on tc.ConnectionID = pub.TargetConnectionID
				left join z.SyncProgress g on g.ConfigID = c.ConfigID
			where c.ConfigID = @ConfigID;

		if not exists (select 1 from #CleanupConfigs)
			throw 50000, 'Could not find the Sync config.', 1;
		if @PublicationID is not null and exists (select 1 from #CleanupConfigs where PublicationID <> @PublicationID)
			throw 50000, '@ConfigID does not belong to @PublicationID.', 1;
		if @CleanPubName is not null and not exists (select 1 from z.SyncPublication where PublicationID = (select PublicationID from #CleanupConfigs) and Name = @CleanPubName)
			throw 50000, '@ConfigID does not belong to @PublicationName.', 1;

		insert into #CleanupPubs (PublicationID, IsActive)
			select distinct pub.PublicationID, pub.IsActive
			from #CleanupConfigs c
				inner join z.SyncPublication pub on pub.PublicationID = c.PublicationID;
	end
	else if @PublicationID is not null or @CleanPubName is not null
	begin
		declare	@ResolvedPubID int, @ResolvedPubName nvarchar(128), @ResolvedPubActive bit;
		select	@ResolvedPubID = PublicationID,
				@ResolvedPubName = Name,
				@ResolvedPubActive = IsActive
		from z.SyncPublication
		where (@PublicationID is not null and PublicationID = @PublicationID)
			or (@PublicationID is null and Name = @CleanPubName);

		if @ResolvedPubID is null
			throw 50000, 'Could not find the Sync publication.', 1;
		if @PublicationID is not null and @CleanPubName is not null and @ResolvedPubName <> @CleanPubName
			throw 50000, '@PublicationID and @PublicationName refer to different publications.', 1;

		insert into #CleanupPubs (PublicationID, IsActive)
			values (@ResolvedPubID, @ResolvedPubActive);

		insert into #CleanupConfigs(
										ConfigID, PublicationID, TargetDatabase, IsRemote, FilterName, ConfigActive,
										SourceParam1, ReplacementParam2, TargetObject, LifecycleState, BackupParam6
									)
			select	c.ConfigID, c.PublicationID, isnull(sc.DatabaseName, db_name()),
					iif(sc.ConnectionString is not null or tc.ConnectionString is not null or pub.SourceConnectionID <> pub.TargetConnectionID, 1, 0),
					f.Name, c.IsActive,
					isnull(try_convert(nvarchar(520), c.Param1), N''),
					try_convert(nvarchar(520), c.Param2),
					c.TargetObject,
					try_convert(nvarchar(50), g.Param5),
					try_convert(nvarchar(520), g.Param6)
			from z.SyncConfig c
				inner join z.SyncFilter f on f.FilterID = c.FilterID
				inner join z.SyncPublication pub on pub.PublicationID = c.PublicationID
				inner join z.SyncConnection sc on sc.ConnectionID = pub.SourceConnectionID
				inner join z.SyncConnection tc on tc.ConnectionID = pub.TargetConnectionID
				left join z.SyncProgress g on g.ConfigID = c.ConfigID
			where c.PublicationID = @ResolvedPubID;
	end
	else
	begin
		declare	@FilterTable nvarchar(128) = parsename(@CleanTableName, 1);
		insert into #CleanupConfigs(
										ConfigID, PublicationID, TargetDatabase, IsRemote, FilterName, ConfigActive,
										SourceParam1, ReplacementParam2, TargetObject, LifecycleState, BackupParam6
									)
			select	c.ConfigID, c.PublicationID, isnull(sc.DatabaseName, db_name()),
					iif(sc.ConnectionString is not null or tc.ConnectionString is not null or pub.SourceConnectionID <> pub.TargetConnectionID, 1, 0),
					f.Name, c.IsActive,
					isnull(try_convert(nvarchar(520), c.Param1), N''),
					try_convert(nvarchar(520), c.Param2),
					c.TargetObject,
					try_convert(nvarchar(50), g.Param5),
					try_convert(nvarchar(520), g.Param6)
			from z.SyncConfig c
				inner join z.SyncFilter f on f.FilterID = c.FilterID
				inner join z.SyncPublication pub on pub.PublicationID = c.PublicationID
				inner join z.SyncConnection sc on sc.ConnectionID = pub.SourceConnectionID
				inner join z.SyncConnection tc on tc.ConnectionID = pub.TargetConnectionID
				left join z.SyncProgress g on g.ConfigID = c.ConfigID
			where f.Name = N'ChangeTracking'
				and try_convert(nvarchar(50), g.Param5) in (N'Prepared', N'Swapped', N'Cancelled')
				and parsename(try_convert(nvarchar(520), c.Param1), 1) = @FilterTable
				and (c.IsActive = 1 or (try_convert(nvarchar(50), g.Param5) = N'Swapped' and g.Param6 is not null));
	end;

	if @CleanTableName is not null
	begin
		declare	@FilterSchema sysname = parsename(@CleanTableName, 2),
				@FilterTableObj nvarchar(128) = parsename(@CleanTableName, 1),
				@CheckDb sysname, @CheckProc nvarchar(300), @ResolvedTableQuoted nvarchar(520);

		declare cResolveCleanupTable cursor local static forward_only read_only for
			select distinct TargetDatabase
			from #CleanupConfigs
			where IsRemote = 0;
		open cResolveCleanupTable;
		fetch next from cResolveCleanupTable into @CheckDb;
		while @@fetch_status = 0
		begin
			if exists (select 1 from sys.databases where name = @CheckDb and state = 0 and has_dbaccess(name) = 1)
			begin
				select	@CheckProc = quotename(@CheckDb) + N'.sys.sp_executesql',
						@ResolvedTableQuoted = null;
				exec @CheckProc	N'
select	@ResolvedTableQuoted = quotename(schema_name(schema_id)) + N''.'' + quotename(name)
from sys.tables
where object_id = object_id(@CleanTableName, N''U'');

update #CleanupConfigs
	set SourceExists = iif(object_id(SourceParam1, N''U'') is not null, 1, 0)
where TargetDatabase = @CheckDb;',
								N'@CleanTableName nvarchar(max), @CheckDb sysname, @ResolvedTableQuoted nvarchar(520) output',
								@CleanTableName = @CleanTableName,
								@CheckDb = @CheckDb,
								@ResolvedTableQuoted = @ResolvedTableQuoted output;

				if @ResolvedTableQuoted is not null
					update #CleanupConfigs
						set MatchesTable = 1
					where TargetDatabase = @CheckDb
						and SourceParam1 collate Latin1_General_100_BIN2 = @ResolvedTableQuoted collate Latin1_General_100_BIN2;
				else
					update #CleanupConfigs
						set MatchesTable = 1
					where TargetDatabase = @CheckDb
						and SourceExists = 0
						and parsename(SourceParam1, 1) = @FilterTableObj
						and parsename(SourceParam1, 2) = isnull(@FilterSchema, N'dbo');
			end;
			fetch next from cResolveCleanupTable into @CheckDb;
		end;
		close cResolveCleanupTable;
		deallocate cResolveCleanupTable;

		delete from #CleanupConfigs where MatchesTable = 0;

		if not exists (select 1 from #CleanupConfigs)
			throw 50000, 'Could not find a swap config matching @TableName.', 1;

		if @PublicationID is null and @CleanPubName is null and @ConfigID is null
		begin
			if (select count(*) from #CleanupConfigs) > 1
				throw 50000, 'Multiple swap configs match @TableName; specify @PublicationID, @PublicationName, or @ConfigID.', 1;

			insert into #CleanupPubs (PublicationID, IsActive)
				select distinct pub.PublicationID, pub.IsActive
				from #CleanupConfigs c
					inner join z.SyncPublication pub on pub.PublicationID = c.PublicationID
				where not exists (select 1 from #CleanupPubs p where p.PublicationID = pub.PublicationID);
		end;
	end;

	if exists (select 1 from #CleanupConfigs where IsRemote = 1)
		throw 50000, 'Swap cleanup supports only local same-instance database connections.', 1;
	if exists (select 1 from #CleanupConfigs where FilterName <> N'ChangeTracking' or isnull(LifecycleState, N'') not in (N'Prepared', N'Swapped', N'Cancelled'))
		throw 50000, 'Swap cleanup supports only ChangeTracking swap configs.', 1;

	update #CleanupConfigs
		set InterfaceQuoted = case
									when parsename(TargetObject, 1) is not null and parsename(TargetObject, 2) is not null and parsename(TargetObject, 3) is null and parsename(TargetObject, 4) is null
									then quotename(parsename(TargetObject, 2)) + N'.' + quotename(parsename(TargetObject, 1))
								end,
			ReplacementQuoted = case
									when parsename(ReplacementParam2, 1) is not null and parsename(ReplacementParam2, 2) is not null and parsename(ReplacementParam2, 3) is null and parsename(ReplacementParam2, 4) is null
									then quotename(parsename(ReplacementParam2, 2)) + N'.' + quotename(parsename(ReplacementParam2, 1))
								end,
			BackupQuoted = iif(
								nullif(trim(BackupParam6), N'') is not null and parsename(SourceParam1, 2) is not null,
								quotename(parsename(SourceParam1, 2)) + N'.' + quotename(BackupParam6),
								null
							);

	declare	@DbName sysname, @DbProc nvarchar(300), @CfgID int, @LockSlot int, @SemaphoreName nvarchar(200);

	if @IsShowPlan = 1
	begin
		declare cPlanInspect cursor local static forward_only read_only for
			select distinct TargetDatabase
			from #CleanupConfigs;
		open cPlanInspect;
		fetch next from cPlanInspect into @DbName;
		while @@fetch_status = 0
		begin
			if not exists (select 1 from sys.databases where name = @DbName and state = 0 and has_dbaccess(name) = 1)
				throw 50000, 'Target database must be online and accessible.', 1;

			select	@DbProc = quotename(@DbName) + N'.sys.sp_executesql';
			exec @DbProc	N'
update #CleanupConfigs
	set InterfaceExists = iif(InterfaceQuoted is not null and object_id(InterfaceQuoted, N''V'') is not null, 1, 0),
		ReplacementExists = iif(LifecycleState = N''Prepared'' and ReplacementQuoted is not null and object_id(ReplacementQuoted, N''U'') is not null, 1, 0),
		BackupExists = iif(LifecycleState = N''Swapped'' and @IsDropBackup = 1 and BackupQuoted is not null and object_id(BackupQuoted, N''U'') is not null, 1, 0)
where TargetDatabase = @DbName;',
							N'@DbName sysname, @IsDropBackup bit',
							@DbName = @DbName,
							@IsDropBackup = @IsDropBackup;

			fetch next from cPlanInspect into @DbName;
		end;
		close cPlanInspect;
		deallocate cPlanInspect;

		create table #CleanupPlan (Ordinal int identity(1, 1) not null primary key, PartName varchar(40) not null, Definition nvarchar(max) not null);

		insert into #CleanupPlan (PartName, Definition)
			select	'Drop Interface',
					N'drop view if exists ' + InterfaceQuoted + N';'
			from #CleanupConfigs
			where InterfaceExists = 1
			order by ConfigID;

		insert into #CleanupPlan (PartName, Definition)
			select	'Drop Replacement',
					N'drop table if exists ' + ReplacementQuoted + N';'
			from #CleanupConfigs
			where ReplacementExists = 1
			order by ConfigID;

		insert into #CleanupPlan (PartName, Definition)
			select	'Drop Backup',
					N'drop table if exists ' + BackupQuoted + N';'
			from #CleanupConfigs
			where BackupExists = 1
			order by ConfigID;

		insert into #CleanupPlan (PartName, Definition)
			select	'Disable Config',
					N'update z.SyncConfig set IsActive = 0 where ConfigID = ' + cast(ConfigID as nvarchar(20)) + N';'
			from #CleanupConfigs
			where ConfigActive = 1
			order by ConfigID;

		insert into #CleanupPlan (PartName, Definition)
			select	'Update Progress',
					N'update z.SyncProgress set '
					+ case
						when LifecycleState = N'Prepared' then N'Param5 = N''Cancelled'''
						else N'Param6 = null'
					  end
					+ N' where ConfigID = ' + cast(ConfigID as nvarchar(20)) + N';'
			from #CleanupConfigs
			where LifecycleState = N'Prepared'
				or (LifecycleState = N'Swapped' and @IsDropBackup = 1 and BackupParam6 is not null)
			order by ConfigID;

		insert into #CleanupPlan (PartName, Definition)
			select	'Disable Publication',
					N'update z.SyncPublication set IsActive = 0 where PublicationID = ' + cast(p.PublicationID as nvarchar(20)) + N';'
			from #CleanupPubs p
			where p.IsActive = 1
				and (
						@IsWholePublication = 1
						or not exists (
											select	1
											from z.SyncConfig c
											where c.PublicationID = p.PublicationID
												and c.IsActive = 1
												and not exists (select 1 from #CleanupConfigs t where t.ConfigID = c.ConfigID)
										)
					)
			order by p.PublicationID;

		select	Ordinal, PartName, Definition
		from #CleanupPlan
		order by Ordinal;
		return;
	end;

	begin try
		save tran z_usp_SwapTableCleanup;

		-- 1. Acquire transaction-scoped Sync semaphore(s) in deterministic ConfigID order.
		declare cSemaphores cursor local static forward_only read_only for
			select	ConfigID
			from #CleanupConfigs
			order by ConfigID;
		open cSemaphores;
		fetch next from cSemaphores into @CfgID;
		while @@fetch_status = 0
		begin
			select	@SemaphoreName = N'z.Sync:' + cast(@CfgID as nvarchar(20)),
					@LockSlot = 0;
			exec @LockSlot = z.usp_AcquireSemaphore @SemaphoreName = @SemaphoreName, @TotalCount = 1, @LockOwner = 'Transaction', @LockTimeout = -1;
			if isnull(@LockSlot, 0) < 1
				throw 50000, 'Failed to acquire transaction-scoped Sync semaphore for cleanup.', 1;
			fetch next from cSemaphores into @CfgID;
		end;
		close cSemaphores;
		deallocate cSemaphores;

		-- 2. Re-read settled lifecycle state and backup name after waiting for any in-flight work.
		update t
			set ConfigActive = c.IsActive,
				LifecycleState = try_convert(nvarchar(50), g.Param5),
				BackupParam6 = try_convert(nvarchar(520), g.Param6),
				BackupQuoted = iif(
									nullif(trim(try_convert(nvarchar(520), g.Param6)), N'') is not null and parsename(t.SourceParam1, 2) is not null,
									quotename(parsename(t.SourceParam1, 2)) + N'.' + quotename(try_convert(nvarchar(520), g.Param6)),
									null
								)
		from #CleanupConfigs t
			inner join z.SyncConfig c on c.ConfigID = t.ConfigID
			left join z.SyncProgress g on g.ConfigID = t.ConfigID;

		-- 3. Drop temporary _Interface view(s), unswapped shadow tables, and eligible backup tables in target DB(s).
		declare	@DropSQL nvarchar(max);
		declare cDropDb cursor local static forward_only read_only for
			select distinct TargetDatabase
			from #CleanupConfigs;
		open cDropDb;
		fetch next from cDropDb into @DbName;
		while @@fetch_status = 0
		begin
			if not exists (select 1 from sys.databases where name = @DbName and state = 0 and has_dbaccess(name) = 1)
				throw 50000, 'Target database must be online and accessible.', 1;

			select	@DbProc = quotename(@DbName) + N'.sys.sp_executesql';
			exec @DbProc	N'
update #CleanupConfigs
	set InterfaceExists = iif(InterfaceQuoted is not null and object_id(InterfaceQuoted, N''V'') is not null, 1, 0),
		ReplacementExists = iif(LifecycleState = N''Prepared'' and ReplacementQuoted is not null and object_id(ReplacementQuoted, N''U'') is not null, 1, 0),
		BackupExists = iif(LifecycleState = N''Swapped'' and @IsDropBackup = 1 and BackupQuoted is not null and object_id(BackupQuoted, N''U'') is not null, 1, 0)
where TargetDatabase = @DbName;',
							N'@DbName sysname, @IsDropBackup bit',
							@DbName = @DbName,
							@IsDropBackup = @IsDropBackup;

			select	@DropSQL = string_agg(cast(Stmt as nvarchar(max)), N' ') within group (order by StepOrder, ConfigID)
			from (
					select	1 StepOrder, ConfigID, N'drop view if exists ' + InterfaceQuoted + N';' Stmt
					from #CleanupConfigs
					where TargetDatabase = @DbName and InterfaceExists = 1
					union all
					select	2 StepOrder, ConfigID, N'drop table if exists ' + ReplacementQuoted + N';' Stmt
					from #CleanupConfigs
					where TargetDatabase = @DbName and ReplacementExists = 1
					union all
					select	3 StepOrder, ConfigID, N'drop table if exists ' + BackupQuoted + N';' Stmt
					from #CleanupConfigs
					where TargetDatabase = @DbName and BackupExists = 1
				) s;

			if @DropSQL is not null
				exec @DbProc @DropSQL;

			fetch next from cDropDb into @DbName;
		end;
		close cDropDb;
		deallocate cDropDb;

		-- 4. Disable targeted configs, mark unswapped configs Cancelled, and clear dropped backup references.
		update c
			set IsActive = 0
		from z.SyncConfig c
			inner join #CleanupConfigs t on t.ConfigID = c.ConfigID
		where c.IsActive <> 0;

		update g
			set Param5 = case
							when t.LifecycleState = N'Prepared' then N'Cancelled'
							else g.Param5
						 end,
				Param6 = case
							when t.LifecycleState = N'Swapped' and @IsDropBackup = 1 then null
							else g.Param6
						 end
		from z.SyncProgress g
			inner join #CleanupConfigs t on t.ConfigID = g.ConfigID
		where t.LifecycleState = N'Prepared'
			or (t.LifecycleState = N'Swapped' and @IsDropBackup = 1 and g.Param6 is not null);

		-- 5. Disable publication when targeting whole publication or when no active configs remain.
		update p
			set IsActive = 0
		from z.SyncPublication p
			inner join #CleanupPubs t on t.PublicationID = p.PublicationID
		where p.IsActive <> 0
			and (
					@IsWholePublication = 1
					or not exists (
										select	1
										from z.SyncConfig c
										where c.PublicationID = p.PublicationID
											and c.IsActive = 1
									)
				);
	end try
	begin catch
		if xact_state() = 1
			rollback tran z_usp_SwapTableCleanup;
		throw;
	end catch;
end
go
