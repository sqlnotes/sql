/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/030-Swap/modules/1070%20Procedures/z.usp_SwapTableCutover.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/030-Swap/docs/readme.md#zusp_swaptablecutover

Performs lossless cutover of one or more prepared and initialized swap configs within a
caller-initiated transaction: acquires transaction-scoped Sync semaphores, drains online
Change Tracking deltas, acquires deterministic object_id-ordered TABLOCKX locks, runs one
final guaranteed delta pass, copies object permissions and ownership, swaps tables via
z.usp_SwapTable or z.usp_SwapTables, drops temporary Sync interface views, and records the
Swapped state and retained backup table names.
*/
create or alter procedure z.usp_SwapTableCutover
(
	@PublicationID int = null,
	@PublicationName nvarchar(128) = null,
	@TableName nvarchar(max) = null,
	@ConfigID int = null,
	@BackupTableName nvarchar(128) = null,
	@BackupTables nvarchar(max) = null output,
	@DropBackupTable bit = 0,
	@WithCheck bit = 1,
	@FinalSyncIterations int = 3,
	@ShowPlan bit = 0
)
as
begin
	set nocount, xact_abort on;
	declare	@IsShowPlan bit = isnull(@ShowPlan, 0),
			@IsDropBackup bit = isnull(@DropBackupTable, 0),
			@IsWithCheck bit = isnull(@WithCheck, 1);

	if @IsShowPlan = 0 and @@trancount = 0
		throw 50000, 'z.usp_SwapTableCutover must be executed within an active transaction.', 1;
	if @IsShowPlan = 0
		and exists (select 1 from sys.dm_exec_sessions where session_id = @@spid and transaction_isolation_level in (1, 5))
		throw 50000, 'z.usp_SwapTableCutover cannot run under READ UNCOMMITTED or SNAPSHOT isolation; use READ COMMITTED, REPEATABLE READ, or SERIALIZABLE.', 1;

	if @FinalSyncIterations is null
		select	@FinalSyncIterations = 3;
	if @FinalSyncIterations < 0
		throw 50000, '@FinalSyncIterations must be non-negative.', 1;

	declare	@CleanPubName nvarchar(128) = nullif(trim(@PublicationName), N''),
			@CleanTableName nvarchar(max) = nullif(trim(@TableName), N''),
			@CleanBackupName nvarchar(128) = nullif(trim(@BackupTableName), N'');

	if @PublicationID is null and @CleanPubName is null and @CleanTableName is null and @ConfigID is null
		throw 50000, 'Specify @PublicationID, @PublicationName, @ConfigID, or @TableName.', 1;

	if @CleanTableName is not null
		and (
				parsename(@CleanTableName, 3) is not null
				or parsename(@CleanTableName, 4) is not null
				or parsename(@CleanTableName, 1) is null
			)
		throw 50000, '@TableName must be a valid one- or two-part table name.', 1;

	create table #CutoverConfigs(
									ConfigID int not null primary key, PublicationID int not null, TargetDatabase sysname not null,
									SyncDbParam nvarchar(128), SourceConnectionID int not null, TargetConnectionID int not null,
									IsolationLevel varchar(32) not null, IsRemote bit not null, IsConnActive bit not null,
									IsPubActive bit not null, FilterName nvarchar(128) not null,
									SourceTableName nvarchar(520) not null, ReplacementTableName nvarchar(520) not null,
									TargetObject nvarchar(256) not null, FilteredScript nvarchar(max) not null, BatchSize int not null,
									SourceObjectID int, TargetObjectID int, SourceSchemaID int, TargetSchemaID int,
									SourceSchema nvarchar(128), SourceTable nvarchar(128), BackupTableName nvarchar(128),
									SavedParam4 bigint, MinValidVersion bigint, MatchesTable bit not null default (0)
								);

	if @ConfigID is not null
	begin
		insert into #CutoverConfigs(
										ConfigID, PublicationID, TargetDatabase, SyncDbParam, SourceConnectionID, TargetConnectionID,
										IsolationLevel, IsRemote, IsConnActive, IsPubActive, FilterName,
										SourceTableName, ReplacementTableName, TargetObject, FilteredScript, BatchSize
									)
			select	c.ConfigID, c.PublicationID, isnull(sc.DatabaseName, db_name()), sc.DatabaseName,
					pub.SourceConnectionID, pub.TargetConnectionID, pub.SourceTransactionIsolationLevel,
					iif(sc.ConnectionString is not null or tc.ConnectionString is not null or pub.SourceConnectionID <> pub.TargetConnectionID, 1, 0),
					sc.IsActive & tc.IsActive, pub.IsActive, f.Name,
					isnull(try_convert(nvarchar(520), c.Param1), N''),
					isnull(try_convert(nvarchar(520), c.Param2), N''),
					c.TargetObject, c.FilteredScript, c.BatchSize
			from z.SyncConfig c
				inner join z.SyncFilter f on f.FilterID = c.FilterID
				inner join z.SyncPublication pub on pub.PublicationID = c.PublicationID
				inner join z.SyncConnection sc on sc.ConnectionID = pub.SourceConnectionID
				inner join z.SyncConnection tc on tc.ConnectionID = pub.TargetConnectionID
			where c.ConfigID = @ConfigID
				and c.IsActive = 1;

		if not exists (select 1 from #CutoverConfigs)
			throw 50000, 'Could not find an active Sync config for cutover.', 1;
		if @PublicationID is not null and exists (select 1 from #CutoverConfigs where PublicationID <> @PublicationID)
			throw 50000, '@ConfigID does not belong to @PublicationID.', 1;
		if @CleanPubName is not null and not exists (select 1 from z.SyncPublication where PublicationID = (select PublicationID from #CutoverConfigs) and Name = @CleanPubName)
			throw 50000, '@ConfigID does not belong to @PublicationName.', 1;
	end
	else if @PublicationID is not null or @CleanPubName is not null
	begin
		declare	@ResolvedPubID int, @ResolvedPubName nvarchar(128);
		select	@ResolvedPubID = PublicationID,
				@ResolvedPubName = Name
		from z.SyncPublication
		where (@PublicationID is not null and PublicationID = @PublicationID)
			or (@PublicationID is null and Name = @CleanPubName);

		if @ResolvedPubID is null
			throw 50000, 'Could not find the Sync publication.', 1;
		if @PublicationID is not null and @CleanPubName is not null and @ResolvedPubName <> @CleanPubName
			throw 50000, '@PublicationID and @PublicationName refer to different publications.', 1;

		insert into #CutoverConfigs(
										ConfigID, PublicationID, TargetDatabase, SyncDbParam, SourceConnectionID, TargetConnectionID,
										IsolationLevel, IsRemote, IsConnActive, IsPubActive, FilterName,
										SourceTableName, ReplacementTableName, TargetObject, FilteredScript, BatchSize
									)
			select	c.ConfigID, c.PublicationID, isnull(sc.DatabaseName, db_name()), sc.DatabaseName,
					pub.SourceConnectionID, pub.TargetConnectionID, pub.SourceTransactionIsolationLevel,
					iif(sc.ConnectionString is not null or tc.ConnectionString is not null or pub.SourceConnectionID <> pub.TargetConnectionID, 1, 0),
					sc.IsActive & tc.IsActive, pub.IsActive, f.Name,
					isnull(try_convert(nvarchar(520), c.Param1), N''),
					isnull(try_convert(nvarchar(520), c.Param2), N''),
					c.TargetObject, c.FilteredScript, c.BatchSize
			from z.SyncConfig c
				inner join z.SyncFilter f on f.FilterID = c.FilterID
				inner join z.SyncPublication pub on pub.PublicationID = c.PublicationID
				inner join z.SyncConnection sc on sc.ConnectionID = pub.SourceConnectionID
				inner join z.SyncConnection tc on tc.ConnectionID = pub.TargetConnectionID
			where c.PublicationID = @ResolvedPubID
				and c.IsActive = 1;
	end
	else
	begin
		declare	@FilterTable nvarchar(128) = parsename(@CleanTableName, 1);
		insert into #CutoverConfigs(
										ConfigID, PublicationID, TargetDatabase, SyncDbParam, SourceConnectionID, TargetConnectionID,
										IsolationLevel, IsRemote, IsConnActive, IsPubActive, FilterName,
										SourceTableName, ReplacementTableName, TargetObject, FilteredScript, BatchSize
									)
			select	c.ConfigID, c.PublicationID, isnull(sc.DatabaseName, db_name()), sc.DatabaseName,
					pub.SourceConnectionID, pub.TargetConnectionID, pub.SourceTransactionIsolationLevel,
					iif(sc.ConnectionString is not null or tc.ConnectionString is not null or pub.SourceConnectionID <> pub.TargetConnectionID, 1, 0),
					sc.IsActive & tc.IsActive, pub.IsActive, f.Name,
					isnull(try_convert(nvarchar(520), c.Param1), N''),
					isnull(try_convert(nvarchar(520), c.Param2), N''),
					c.TargetObject, c.FilteredScript, c.BatchSize
			from z.SyncConfig c
				inner join z.SyncFilter f on f.FilterID = c.FilterID
				inner join z.SyncPublication pub on pub.PublicationID = c.PublicationID
				inner join z.SyncConnection sc on sc.ConnectionID = pub.SourceConnectionID
				inner join z.SyncConnection tc on tc.ConnectionID = pub.TargetConnectionID
				left join z.SyncProgress g on g.ConfigID = c.ConfigID
			where c.IsActive = 1
				and pub.IsActive = 1
				and f.Name = N'ChangeTracking'
				and try_convert(nvarchar(50), g.Param5) = N'Prepared'
				and parsename(try_convert(nvarchar(520), c.Param1), 1) = @FilterTable;
	end;

	if @CleanTableName is not null
	begin
		declare	@CheckDb sysname, @CheckProc nvarchar(300), @ResolvedTableQuoted nvarchar(520);
		declare cResolveCutoverTable cursor local static forward_only read_only for
			select distinct TargetDatabase
			from #CutoverConfigs
			where IsRemote = 0;
		open cResolveCutoverTable;
		fetch next from cResolveCutoverTable into @CheckDb;
		while @@fetch_status = 0
		begin
			if exists (select 1 from sys.databases where name = @CheckDb and state = 0 and has_dbaccess(name) = 1)
			begin
				select	@CheckProc = quotename(@CheckDb) + N'.sys.sp_executesql',
						@ResolvedTableQuoted = null;
				exec @CheckProc	N'
select	@ResolvedTableQuoted = quotename(schema_name(schema_id)) + N''.'' + quotename(name)
from sys.tables
where object_id = object_id(@CleanTableName, N''U'');',
								N'@CleanTableName nvarchar(max), @ResolvedTableQuoted nvarchar(520) output',
								@CleanTableName = @CleanTableName,
								@ResolvedTableQuoted = @ResolvedTableQuoted output;

				if @ResolvedTableQuoted is not null
					update #CutoverConfigs
						set MatchesTable = 1
					where TargetDatabase = @CheckDb
						and SourceTableName collate Latin1_General_100_BIN2 = @ResolvedTableQuoted collate Latin1_General_100_BIN2;
			end;
			fetch next from cResolveCutoverTable into @CheckDb;
		end;
		close cResolveCutoverTable;
		deallocate cResolveCutoverTable;

		delete from #CutoverConfigs where MatchesTable = 0;
	end;

	if not exists (select 1 from #CutoverConfigs)
		throw 50000, 'No active prepared swap configs found for cutover.', 1;
	if @ConfigID is null and @PublicationID is null and @CleanPubName is null
		and (select count(distinct PublicationID) from #CutoverConfigs) > 1
		throw 50000, 'Multiple active swap configs match @TableName; specify @PublicationID, @PublicationName, or @ConfigID.', 1;

	if exists (select 1 from #CutoverConfigs where IsRemote = 1)
		throw 50000, 'Swap cutover supports only local same-instance database connections.', 1;
	if exists (select 1 from #CutoverConfigs where IsPubActive = 0 or IsConnActive = 0)
		throw 50000, 'Swap publication and connections must be active for cutover.', 1;
	if exists (select 1 from #CutoverConfigs where FilterName <> N'ChangeTracking')
		throw 50000, 'Swap cutover configs must use the ChangeTracking filter.', 1;
	if exists (select 1 from #CutoverConfigs where IsolationLevel collate Latin1_General_100_CI_AS = 'read uncommitted')
		throw 50000, 'Swap publication SourceTransactionIsolationLevel cannot be read uncommitted.', 1;
	if (select count(distinct SourceConnectionID) from #CutoverConfigs) > 1
		throw 50000, 'All configs in a cutover batch must target the same database.', 1;
	if @CleanBackupName is not null and (select count(*) from #CutoverConfigs) > 1
		throw 50000, '@BackupTableName cannot be specified when cutting over multiple tables.', 1;
	if exists (
					select	1
					from #CutoverConfigs
					where nullif(trim(SourceTableName), N'') is null
						or nullif(trim(ReplacementTableName), N'') is null
						or parsename(TargetObject, 1) is null
						or parsename(TargetObject, 2) is null
						or parsename(TargetObject, 3) is not null
						or parsename(TargetObject, 4) is not null
				)
		throw 50000, 'Swap config metadata (Param1, Param2, or TargetObject) is invalid.', 1;

	declare	@TargetDatabase sysname = (select top (1) TargetDatabase from #CutoverConfigs),
			@SyncDbParam sysname = (select top (1) SyncDbParam from #CutoverConfigs),
			@ConfigCount int = (select count(*) from #CutoverConfigs);

	if not exists (select 1 from sys.databases where name = @TargetDatabase and state = 0 and has_dbaccess(name) = 1)
		throw 50000, 'Target database must be online and accessible.', 1;

	declare	@DatabaseExecutor nvarchar(300) = quotename(@TargetDatabase) + N'.sys.sp_executesql',
			@SemaphoreName nvarchar(200),
			@LockSlot int,
			@SessionID int = @@spid,
			@CfgID int, @CfgPubID int, @CfgSource nvarchar(520), @CfgReplacement nvarchar(520),
			@CfgTargetObject nvarchar(256), @CfgFilteredScript nvarchar(max), @CfgBatchSize int,
			@CfgSavedParam4 bigint, @CfgMinValid bigint,
			@P1 sql_variant, @P2 sql_variant, @P3 sql_variant, @P4 sql_variant, @P5 sql_variant, @P6 sql_variant,
			@InitDone bit, @PassBatchCount int, @PassTotalRows bigint, @PassStart datetime2(7), @PassEnd datetime2(7);

	create table #CutoverLockTables(ObjectID int not null primary key, QuotedName nvarchar(520) not null);

	if @IsShowPlan = 1
	begin
		update t
			set SavedParam4 = try_convert(bigint, g.Param4)
		from #CutoverConfigs t
			inner join z.SyncProgress g on g.ConfigID = t.ConfigID
		where try_convert(nvarchar(50), g.Param5) = N'Prepared'
			and g.IsInitializationCompleted = 1
			and isnull(g.ErrorCount, 0) = 0
			and g.CurrentError is null
			and g.EndDate is not null;

		if (select count(*) from #CutoverConfigs where SavedParam4 is not null) <> @ConfigCount
			throw 50000, 'All targeted swap configs must be Prepared, initialization-completed, cleanly finished, and error-free before cutover.', 1;

		exec @DatabaseExecutor	N'
update t
	set SourceObjectID = s.object_id,
		SourceSchemaID = s.schema_id,
		SourceSchema = schema_name(s.schema_id),
		SourceTable = s.name,
		TargetObjectID = r.object_id,
		TargetSchemaID = r.schema_id,
		MinValidVersion = change_tracking_min_valid_version(s.object_id)
from #CutoverConfigs t
	left join sys.tables s on s.object_id = object_id(t.SourceTableName, N''U'')
	left join sys.tables r on r.object_id = object_id(t.ReplacementTableName, N''U'');';

		if exists (select 1 from #CutoverConfigs where SourceObjectID is null or TargetObjectID is null or SourceObjectID = TargetObjectID or SourceSchemaID <> TargetSchemaID)
			throw 50000, 'Source and replacement tables must exist in the same schema of the target database.', 1;
		if exists (select 1 from #CutoverConfigs where MinValidVersion is null)
			throw 50000, 'Change Tracking is not enabled on one or more source tables.', 1;
		if exists (select 1 from #CutoverConfigs where SavedParam4 < MinValidVersion)
			throw 50000, 'Change Tracking minimum valid version has advanced past the last synced watermark; re-initialize before cutover.', 1;

		exec @DatabaseExecutor	N'
insert into #CutoverLockTables (ObjectID, QuotedName)
	select distinct ObjectID, QuotedName
	from (
			select	SourceObjectID ObjectID, SourceTableName QuotedName from #CutoverConfigs
			union
			select	TargetObjectID ObjectID, ReplacementTableName QuotedName from #CutoverConfigs
			union
			select	fk.parent_object_id ObjectID, quotename(object_schema_name(fk.parent_object_id)) + N''.'' + quotename(object_name(fk.parent_object_id)) QuotedName
			from sys.foreign_keys fk
				inner join #CutoverConfigs c on c.SourceObjectID = fk.referenced_object_id
			where not exists (select 1 from #CutoverConfigs x where x.SourceObjectID = fk.parent_object_id or x.TargetObjectID = fk.parent_object_id)
			union
			select	fk.referenced_object_id ObjectID, quotename(object_schema_name(fk.referenced_object_id)) + N''.'' + quotename(object_name(fk.referenced_object_id)) QuotedName
			from sys.foreign_keys fk
				inner join #CutoverConfigs c on c.SourceObjectID = fk.parent_object_id or c.TargetObjectID = fk.parent_object_id
			where not exists (select 1 from #CutoverConfigs x where x.SourceObjectID = fk.referenced_object_id or x.TargetObjectID = fk.referenced_object_id)
		) l;',
								N'';

		create table #CutoverPlan (Ordinal int identity(1, 1) not null primary key, PartName varchar(40) not null, Definition nvarchar(max) not null);
		create table #SubPlan (SubOrdinal int not null, PartName varchar(40) not null, Definition nvarchar(max) not null);

		if @FinalSyncIterations > 0
			insert into #CutoverPlan (PartName, Definition)
				select	'Online Drain',
						N'-- Up to ' + cast(@FinalSyncIterations as nvarchar(10))
						+ N' pre-lock drain delta iteration(s) (stopping on 0 rows): z.usp_SyncEvaluateFilter + z.usp_SyncCopy on ConfigID = '
						+ cast(ConfigID as nvarchar(20)) + N' (' + SourceTableName + N' -> ' + TargetObject + N').'
				from #CutoverConfigs
				order by ConfigID;

		insert into #CutoverPlan (PartName, Definition)
			select	'Lock',
					N'declare @LockDummy int; select top (0) @LockDummy = 1 from ' + QuotedName + N' with (tablockx, holdlock);'
			from #CutoverLockTables
			order by ObjectID;

		insert into #CutoverPlan (PartName, Definition)
			select	'Final Delta',
					N'-- Guaranteed locked delta pass: z.usp_SyncEvaluateFilter + z.usp_SyncCopy on ConfigID = '
					+ cast(ConfigID as nvarchar(20)) + N' (' + SourceTableName + N' -> ' + TargetObject + N').'
			from #CutoverConfigs
			order by ConfigID;

		declare cPlanPerms cursor local static forward_only read_only for
			select	SourceTableName, ReplacementTableName
			from #CutoverConfigs
			order by ConfigID;
		open cPlanPerms;
		fetch next from cPlanPerms into @CfgSource, @CfgReplacement;
		while @@fetch_status = 0
		begin
			truncate table #SubPlan;
			insert into #SubPlan (SubOrdinal, PartName, Definition)
				exec z.usp_CopyObjectPermission	@SourceObject = @CfgSource,
												@TargetObject = @CfgReplacement,
												@ReplaceExisting = 1,
												@ShowPlan = 1,
												@DatabaseName = @TargetDatabase;

			insert into #CutoverPlan (PartName, Definition)
				select	PartName, Definition
				from #SubPlan
				order by SubOrdinal;

			fetch next from cPlanPerms into @CfgSource, @CfgReplacement;
		end;
		close cPlanPerms;
		deallocate cPlanPerms;

		truncate table #SubPlan;
		if @ConfigCount = 1
		begin
			declare	@PlanBackupName nvarchar(128) = @CleanBackupName;
			select top (1) @CfgSource = SourceTableName, @CfgReplacement = ReplacementTableName
			from #CutoverConfigs;

			insert into #SubPlan (SubOrdinal, PartName, Definition)
				exec z.usp_SwapTable	@TableName = @CfgSource,
										@Replacement = @CfgReplacement,
										@BackupTableName = @PlanBackupName output,
										@DropBackupTable = @IsDropBackup,
										@WithCheck = @IsWithCheck,
										@ShowPlan = 1,
										@DatabaseName = @TargetDatabase;

			update #CutoverConfigs set BackupTableName = @PlanBackupName;
			select	@BackupTables = (
										select	SourceTableName TableName,
												ReplacementTableName Replacement,
												BackupTableName
										from #CutoverConfigs
										for json path
									);
		end
		else
		begin
			declare	@PlanTablesJson nvarchar(max) = (
														select	SourceTableName TableName,
																ReplacementTableName Replacement
														from #CutoverConfigs
														order by ConfigID
														for json path
													);
			insert into #SubPlan (SubOrdinal, PartName, Definition)
				exec z.usp_SwapTables	@Tables = @PlanTablesJson,
										@BackupTables = @BackupTables output,
										@DropBackupTable = @IsDropBackup,
										@WithCheck = @IsWithCheck,
										@ShowPlan = 1,
										@DatabaseName = @TargetDatabase;

			update c
				set BackupTableName = j.BackupTableName
			from #CutoverConfigs c
				inner join openjson(@BackupTables) with (
					TableName nvarchar(520) '$.TableName',
					BackupTableName nvarchar(128) '$.BackupTableName'
				) j on j.TableName collate Latin1_General_100_BIN2 = c.SourceTableName collate Latin1_General_100_BIN2;
		end;

		insert into #CutoverPlan (PartName, Definition)
			select	PartName, Definition
			from #SubPlan
			where PartName <> 'Lock'
			order by SubOrdinal;

		insert into #CutoverPlan (PartName, Definition)
			select	'Drop Interface',
					N'drop view if exists ' + quotename(parsename(TargetObject, 2)) + N'.' + quotename(parsename(TargetObject, 1)) + N';'
			from #CutoverConfigs
			order by ConfigID;

		insert into #CutoverPlan (PartName, Definition)
			select	'Update Sync State',
					N'update z.SyncConfig set IsActive = 0 where ConfigID = ' + cast(ConfigID as nvarchar(20)) + N'; '
					+ N'update z.SyncProgress set Param5 = N''Swapped'', Param6 = '
					+ iif(@IsDropBackup = 0, N'N''' + replace(BackupTableName, N'''', N'''''') + N'''', N'null')
					+ N' where ConfigID = ' + cast(ConfigID as nvarchar(20)) + N';'
			from #CutoverConfigs
			order by ConfigID;

		select	Ordinal, PartName, Definition
		from #CutoverPlan
		order by Ordinal;
		return;
	end;

	begin try
		save tran z_usp_SwapTableCutover;

		-- 1. Acquire transaction-scoped Sync semaphores in deterministic ConfigID order to wait for any in-flight Sync ticks.
		declare cSemaphores cursor local static forward_only read_only for
			select	ConfigID
			from #CutoverConfigs
			order by ConfigID;
		open cSemaphores;
		fetch next from cSemaphores into @CfgID;
		while @@fetch_status = 0
		begin
			select	@SemaphoreName = N'z.Sync:' + cast(@CfgID as nvarchar(20)),
					@LockSlot = 0;
			exec @LockSlot = z.usp_AcquireSemaphore @SemaphoreName = @SemaphoreName, @TotalCount = 1, @LockOwner = 'Transaction', @LockTimeout = -1;
			if isnull(@LockSlot, 0) < 1
				throw 50000, 'Failed to acquire transaction-scoped Sync semaphore for cutover.', 1;
			fetch next from cSemaphores into @CfgID;
		end;
		close cSemaphores;
		deallocate cSemaphores;

		-- 2. Re-read settled SyncConfig and SyncProgress state after semaphore acquisition.
		update t
			set SavedParam4 = try_convert(bigint, g.Param4)
		from #CutoverConfigs t
			inner join z.SyncConfig c on c.ConfigID = t.ConfigID
			inner join z.SyncProgress g on g.ConfigID = t.ConfigID
		where c.IsActive = 1
			and try_convert(nvarchar(50), g.Param5) = N'Prepared'
			and g.IsInitializationCompleted = 1
			and isnull(g.ErrorCount, 0) = 0
			and g.CurrentError is null
			and g.EndDate is not null;

		if (select count(*) from #CutoverConfigs where SavedParam4 is not null) <> @ConfigCount
			throw 50000, 'All targeted swap configs must be Prepared, initialization-completed, cleanly finished, and error-free before cutover.', 1;

		-- 3. Resolve target database objects and verify Change Tracking retention covers our saved watermark.
		exec @DatabaseExecutor	N'
update t
	set SourceObjectID = s.object_id,
		SourceSchemaID = s.schema_id,
		SourceSchema = schema_name(s.schema_id),
		SourceTable = s.name,
		TargetObjectID = r.object_id,
		TargetSchemaID = r.schema_id,
		MinValidVersion = change_tracking_min_valid_version(s.object_id)
from #CutoverConfigs t
	left join sys.tables s on s.object_id = object_id(t.SourceTableName, N''U'')
	left join sys.tables r on r.object_id = object_id(t.ReplacementTableName, N''U'');';

		if exists (select 1 from #CutoverConfigs where SourceObjectID is null or TargetObjectID is null or SourceObjectID = TargetObjectID or SourceSchemaID <> TargetSchemaID)
			throw 50000, 'Source and replacement tables must exist in the same schema of the target database.', 1;
		if exists (select 1 from #CutoverConfigs where MinValidVersion is null)
			throw 50000, 'Change Tracking is not enabled on one or more source tables.', 1;
		if exists (select 1 from #CutoverConfigs where SavedParam4 < MinValidVersion)
			throw 50000, 'Change Tracking minimum valid version has advanced past the last synced watermark; re-initialize before cutover.', 1;

		-- 4. Run up to @FinalSyncIterations fast online drain deltas (stopping early when a pass delivers 0 rows).
		declare	@Iter int = 1, @IterRows bigint;
		while @Iter <= @FinalSyncIterations
		begin
			select	@IterRows = 0;
			declare cDrainConfigs cursor local static forward_only read_only for
				select	ConfigID, PublicationID, FilteredScript, TargetObject, BatchSize, SavedParam4, MinValidVersion
				from #CutoverConfigs
				order by ConfigID;
			open cDrainConfigs;
			fetch next from cDrainConfigs into @CfgID, @CfgPubID, @CfgFilteredScript, @CfgTargetObject, @CfgBatchSize, @CfgSavedParam4, @CfgMinValid;
			while @@fetch_status = 0
			begin
				if @CfgSavedParam4 < @CfgMinValid
					throw 50000, 'Change Tracking minimum valid version has advanced past the last synced watermark; re-initialize before cutover.', 1;

				select	@PassStart = sysdatetime();
				exec z.usp_UpdateSyncProgress	@ConfigID = @CfgID,
												@StartDate = @PassStart,
												@SourceSessionID = @SessionID,
												@TargetSessionID = @SessionID;

				exec z.usp_SyncEvaluateFilter	@ConfigID = @CfgID,
												@Param1 = @P1 output, @Param2 = @P2 output,
												@Param3 = @P3 output, @Param4 = @P4 output,
												@Param5 = @P5 output, @Param6 = @P6 output,
												@IsInitializationCompleted = @InitDone output;
				if try_convert(bigint, @P3) is null or try_convert(bigint, @P3) > @CfgSavedParam4
					throw 50000, 'Change Tracking minimum valid version has advanced past the last synced watermark; re-initialize before cutover.', 1;

				select	@PassBatchCount = 0, @PassTotalRows = 0;
				exec z.usp_SyncCopy	@ConfigID = @CfgID,
									@PublicationID = @CfgPubID,
									@SourceScript = @CfgFilteredScript,
									@TargetObject = @CfgTargetObject,
									@BatchSize = @CfgBatchSize,
									@Param1 = @P1 output, @Param2 = @P2 output,
									@Param3 = @P3 output, @Param4 = @P4 output,
									@Param5 = @P5 output, @Param6 = @P6 output,
									@SourceDatabaseName = @SyncDbParam,
									@TargetDatabaseName = @SyncDbParam,
									@IsInitializationCompleted = @InitDone output,
									@BatchCount = @PassBatchCount output,
									@TotalRows = @PassTotalRows output;

				select	@PassEnd = sysdatetime();
				exec z.usp_UpdateSyncProgress	@ConfigID = @CfgID,
												@Param3 = @P3, @Param4 = @P4,
												@Param5 = @P5, @Param6 = @P6,
												@BatchCount = @PassBatchCount,
												@TotalRows = @PassTotalRows,
												@EndDate = @PassEnd,
												@IsInitializationCompleted = @InitDone;

				update #CutoverConfigs
					set SavedParam4 = try_convert(bigint, @P4)
				where ConfigID = @CfgID;

				select	@IterRows += @PassTotalRows;
				fetch next from cDrainConfigs into @CfgID, @CfgPubID, @CfgFilteredScript, @CfgTargetObject, @CfgBatchSize, @CfgSavedParam4, @CfgMinValid;
			end;
			close cDrainConfigs;
			deallocate cDrainConfigs;

			if @IterRows = 0
				break;
			select	@Iter += 1;
		end;

		-- 5. Acquire the shared swap applock before taking TABLOCKX locks to avoid swap lock inversion.
		declare	@SwapLockResult int;
		exec @DatabaseExecutor	N'exec @SwapLockResult = sys.sp_getapplock @Resource = N''z.usp_SwapTable'', @LockMode = ''Exclusive'', @LockOwner = ''Transaction'', @LockTimeout = 0;',
								N'@SwapLockResult int output',
								@SwapLockResult = @SwapLockResult output;
		if isnull(@SwapLockResult, -999) < 0
			throw 50000, 'Another table swap execution is already active in the target database.', 1;

		declare	@ChangedObjectCount int = 0;
		exec @DatabaseExecutor	N'
select	@ChangedObjectCount = count(*)
from #CutoverConfigs t
	left join sys.tables s on s.object_id = object_id(t.SourceTableName, N''U'')
	left join sys.tables r on r.object_id = object_id(t.ReplacementTableName, N''U'')
where s.object_id is null
	or r.object_id is null
	or s.object_id <> t.SourceObjectID
	or r.object_id <> t.TargetObjectID;',
								N'@ChangedObjectCount int output',
								@ChangedObjectCount = @ChangedObjectCount output;
		if @ChangedObjectCount > 0
			throw 50000, 'One or more source or replacement tables were recreated or replaced concurrently before cutover; retry or prepare again.', 1;

		-- 6. Acquire deterministic object_id-ordered TABLOCKX, HOLDLOCK on all sources, replacements, and external FK tables.
		declare	@LockSQL nvarchar(max);
		exec @DatabaseExecutor	N'
insert into #CutoverLockTables (ObjectID, QuotedName)
	select distinct ObjectID, QuotedName
	from (
			select	SourceObjectID ObjectID, SourceTableName QuotedName from #CutoverConfigs
			union
			select	TargetObjectID ObjectID, ReplacementTableName QuotedName from #CutoverConfigs
			union
			select	fk.parent_object_id ObjectID, quotename(object_schema_name(fk.parent_object_id)) + N''.'' + quotename(object_name(fk.parent_object_id)) QuotedName
			from sys.foreign_keys fk
				inner join #CutoverConfigs c on c.SourceObjectID = fk.referenced_object_id
			where not exists (select 1 from #CutoverConfigs x where x.SourceObjectID = fk.parent_object_id or x.TargetObjectID = fk.parent_object_id)
			union
			select	fk.referenced_object_id ObjectID, quotename(object_schema_name(fk.referenced_object_id)) + N''.'' + quotename(object_name(fk.referenced_object_id)) QuotedName
			from sys.foreign_keys fk
				inner join #CutoverConfigs c on c.SourceObjectID = fk.parent_object_id or c.TargetObjectID = fk.parent_object_id
			where not exists (select 1 from #CutoverConfigs x where x.SourceObjectID = fk.referenced_object_id or x.TargetObjectID = fk.referenced_object_id)
		) l;',
								N'';

		select	@LockSQL = N'declare @LockDummy int; '
							+ string_agg(cast(N'select top (0) @LockDummy = 1 from ' + QuotedName + N' with (tablockx, holdlock);' as nvarchar(max)), N' ') within group (order by ObjectID)
		from #CutoverLockTables;
		exec @DatabaseExecutor @LockSQL;

		-- Refresh min valid version after locks are held and run 1 final guaranteed delta pass.
		exec @DatabaseExecutor	N'
update t
	set MinValidVersion = change_tracking_min_valid_version(t.SourceObjectID)
from #CutoverConfigs t;';

		declare cFinalDelta cursor local static forward_only read_only for
			select	ConfigID, PublicationID, FilteredScript, TargetObject, BatchSize, SavedParam4, MinValidVersion
			from #CutoverConfigs
			order by ConfigID;
		open cFinalDelta;
		fetch next from cFinalDelta into @CfgID, @CfgPubID, @CfgFilteredScript, @CfgTargetObject, @CfgBatchSize, @CfgSavedParam4, @CfgMinValid;
		while @@fetch_status = 0
		begin
			if @CfgMinValid is null or @CfgSavedParam4 < @CfgMinValid
				throw 50000, 'Change Tracking minimum valid version has advanced past the last synced watermark; re-initialize before cutover.', 1;

			select	@PassStart = sysdatetime();
			exec z.usp_UpdateSyncProgress	@ConfigID = @CfgID,
											@StartDate = @PassStart,
											@SourceSessionID = @SessionID,
											@TargetSessionID = @SessionID;

			exec z.usp_SyncEvaluateFilter	@ConfigID = @CfgID,
											@Param1 = @P1 output, @Param2 = @P2 output,
											@Param3 = @P3 output, @Param4 = @P4 output,
											@Param5 = @P5 output, @Param6 = @P6 output,
											@IsInitializationCompleted = @InitDone output;
			if try_convert(bigint, @P3) is null or try_convert(bigint, @P3) > @CfgSavedParam4
				throw 50000, 'Change Tracking minimum valid version has advanced past the last synced watermark; re-initialize before cutover.', 1;

			select	@PassBatchCount = 0, @PassTotalRows = 0;
			exec z.usp_SyncCopy	@ConfigID = @CfgID,
								@PublicationID = @CfgPubID,
								@SourceScript = @CfgFilteredScript,
								@TargetObject = @CfgTargetObject,
								@BatchSize = @CfgBatchSize,
								@Param1 = @P1 output, @Param2 = @P2 output,
								@Param3 = @P3 output, @Param4 = @P4 output,
								@Param5 = @P5 output, @Param6 = @P6 output,
								@SourceDatabaseName = @SyncDbParam,
								@TargetDatabaseName = @SyncDbParam,
								@IsInitializationCompleted = @InitDone output,
								@BatchCount = @PassBatchCount output,
								@TotalRows = @PassTotalRows output;

			select	@PassEnd = sysdatetime();
			exec z.usp_UpdateSyncProgress	@ConfigID = @CfgID,
											@Param3 = @P3, @Param4 = @P4,
											@Param5 = @P5, @Param6 = @P6,
											@BatchCount = @PassBatchCount,
											@TotalRows = @PassTotalRows,
											@EndDate = @PassEnd,
											@IsInitializationCompleted = @InitDone;

			fetch next from cFinalDelta into @CfgID, @CfgPubID, @CfgFilteredScript, @CfgTargetObject, @CfgBatchSize, @CfgSavedParam4, @CfgMinValid;
		end;
		close cFinalDelta;
		deallocate cFinalDelta;

		-- 7. Copy object/column permissions and explicit ownership right before swapping.
		declare cCopyPerms cursor local static forward_only read_only for
			select	SourceTableName, ReplacementTableName
			from #CutoverConfigs
			order by ConfigID;
		open cCopyPerms;
		fetch next from cCopyPerms into @CfgSource, @CfgReplacement;
		while @@fetch_status = 0
		begin
			exec z.usp_CopyObjectPermission	@SourceObject = @CfgSource,
											@TargetObject = @CfgReplacement,
											@ReplaceExisting = 1,
											@DatabaseName = @TargetDatabase;
			fetch next from cCopyPerms into @CfgSource, @CfgReplacement;
		end;
		close cCopyPerms;
		deallocate cCopyPerms;

		-- 8. Atomically swap table(s).
		if @ConfigCount = 1
		begin
			declare	@SingleBackupName nvarchar(128) = @CleanBackupName;
			select top (1) @CfgSource = SourceTableName, @CfgReplacement = ReplacementTableName
			from #CutoverConfigs;

			exec z.usp_SwapTable	@TableName = @CfgSource,
									@Replacement = @CfgReplacement,
									@BackupTableName = @SingleBackupName output,
									@DropBackupTable = @IsDropBackup,
									@WithCheck = @IsWithCheck,
									@ShowPlan = 0,
									@DatabaseName = @TargetDatabase;

			update #CutoverConfigs set BackupTableName = @SingleBackupName;
			select	@BackupTables = (
										select	SourceTableName TableName,
												ReplacementTableName Replacement,
												BackupTableName
										from #CutoverConfigs
										for json path
									);
		end
		else
		begin
			declare	@TablesJson nvarchar(max) = (
													select	SourceTableName TableName,
															ReplacementTableName Replacement
													from #CutoverConfigs
													order by ConfigID
													for json path
												);
			exec z.usp_SwapTables	@Tables = @TablesJson,
									@BackupTables = @BackupTables output,
									@DropBackupTable = @IsDropBackup,
									@WithCheck = @IsWithCheck,
									@ShowPlan = 0,
									@DatabaseName = @TargetDatabase;

			update c
				set BackupTableName = j.BackupTableName
			from #CutoverConfigs c
				inner join openjson(@BackupTables) with (
					TableName nvarchar(520) '$.TableName',
					BackupTableName nvarchar(128) '$.BackupTableName'
				) j on j.TableName collate Latin1_General_100_BIN2 = c.SourceTableName collate Latin1_General_100_BIN2;
		end;

		-- 9. Drop temporary _Interface view(s) and their triggers.
		declare	@DropViewsSQL nvarchar(max);
		select	@DropViewsSQL = string_agg(cast(N'drop view if exists ' + quotename(parsename(TargetObject, 2)) + N'.' + quotename(parsename(TargetObject, 1)) + N';' as nvarchar(max)), N' ') within group (order by ConfigID)
		from #CutoverConfigs;
		exec @DatabaseExecutor @DropViewsSQL;

		-- 10. Mark configs inactive and record Swapped state + retained backup table name.
		update c
			set IsActive = 0
		from z.SyncConfig c
			inner join #CutoverConfigs t on t.ConfigID = c.ConfigID;

		update g
			set Param5 = N'Swapped',
				Param6 = case when @IsDropBackup = 0 then t.BackupTableName else null end
		from z.SyncProgress g
			inner join #CutoverConfigs t on t.ConfigID = g.ConfigID;
	end try
	begin catch
		if xact_state() = 1
			rollback tran z_usp_SwapTableCutover;
		throw;
	end catch;
end
go
