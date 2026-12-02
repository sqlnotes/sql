/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/020-Backup/modules/1070%20Procedures/z.usp_RestoreDatabase.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/020-Backup/docs/reference/z.usp_RestoreDatabase.md

Discovers user database backup sources and restores their latest supported endpoint, preferring log-only continuation.
*/
create or alter procedure z.usp_RestoreDatabase
(
	@BackupPath nvarchar(4000),
	@TargetDatabaseName sysname = null,
	@RecoveryType varchar(10) = 'NORECOVERY',
	@ReplaceExisting bit = 1,
	@OtherRestoreOptions nvarchar(max) = N'stats = 10',
	@DataFolder nvarchar(4000) = null,
	@LogFolder nvarchar(4000) = null,
	@StandbyFolder nvarchar(4000) = null,
	@UseDefaultFolder bit = 1,
	@ShowPlan bit = 0,
	@DropConnections bit = 1,
	@Threads int = 1,
	@Databases nvarchar(max) = null,
	@ExcludedDatabases nvarchar(max) = null
)
as
begin
	set nocount, xact_abort on;
	if @@trancount <> 0
		throw 50000, 'RestoreDatabase cannot run inside a user transaction.', 1;
	if @@options & 2 = 2
		throw 50000, 'RestoreDatabase requires implicit transactions to be disabled.', 1;

	if @ReplaceExisting is null or @ShowPlan is null or @UseDefaultFolder is null or @DropConnections is null
		throw 50000, 'ReplaceExisting, ShowPlan, UseDefaultFolder and DropConnections must not be null.', 1;

	select	@BackupPath = nullif(trim(@BackupPath), N''),
			@TargetDatabaseName = nullif(trim(@TargetDatabaseName), N''),
			@RecoveryType = upper(trim(@RecoveryType)),
			@DataFolder = nullif(trim(@DataFolder), N''),
			@LogFolder = nullif(trim(@LogFolder), N''),
			@StandbyFolder = nullif(trim(@StandbyFolder), N''),
			@Threads = isnull(@Threads, 1),
			@Databases = nullif(trim(@Databases), N''),
			@ExcludedDatabases = nullif(trim(@ExcludedDatabases), N'');

	if @BackupPath is null
		throw 50000, 'BackupPath is required.', 1;
	if @RecoveryType is null or @RecoveryType not in ('NORECOVERY', 'RECOVERY', 'STANDBY')
		throw 50000, 'RecoveryType must be NORECOVERY, RECOVERY or STANDBY.', 1;
	if @Threads <= 0
		throw 50000, '@Threads must be positive.', 1;

	declare	@IsLinux bit = z.fn_IsLinux(), @IsFolder bit = 0, @FileExists bit, @IsUrl bit,
			@HasIncludeFilter bit = 0, @HasExcludeFilter bit = 0,
			@GroupID int, @GroupPrefix nvarchar(4000), @GroupPriority tinyint, @GroupReadAny bit,
			@DiscoveryPass bit = 0, @DiscoveryRoute int, @DiscoveryLSN numeric(25,0), @DiscoveryEnd numeric(25,0),
			@DiscoveryFamily uniqueidentifier, @DiscoveryFork uniqueidentifier,
			@FileID int, @Path nvarchar(4000), @HeaderJson nvarchar(max),
			@DatabaseID int, @Continue bit = 0, @SourceName sysname, @State tinyint, @IsStandby bit, @IsDistributor bit = 0,
			@Outcome varchar(20), @ReachedLSN numeric(25,0), @TargetName sysname, @TargetStandardized nvarchar(128),
			@HintSourceName nvarchar(128), @HintSourceStandardized nvarchar(128),
			@SourceFamily uniqueidentifier, @SourceFamilyText nvarchar(36), @EligibleSources int, @AliasTargets int, @AliasName sysname,
			@ExecutionOutcomeID int, @RunBatchID uniqueidentifier = newid(), @InitStartTime datetime2(3) = sysutcdatetime(),
			@StepEndTime datetime2(3), @ExecSourceName nvarchar(128), @ErrorNumber int, @ErrorMessage nvarchar(512),
			@FailedCount int = 0, @FirstErrorMessage nvarchar(512);

	create table #DistributorDatabases (DatabaseName nvarchar(128) collate database_default not null primary key);
	insert into #DistributorDatabases (DatabaseName)
		select	name
		from sys.databases
		where is_distributor = 1;

	create table #IncludeDatabases (DatabaseName nvarchar(128) collate database_default not null, StandardizedName nvarchar(128) collate database_default, ExactBytes int);
	create table #ExcludeDatabases (DatabaseName nvarchar(128) collate database_default not null, StandardizedName nvarchar(128) collate database_default, ExactBytes int);

	if @Databases is not null and @Databases not in (N'AllDatabases', N'UserDatabases')
	begin
		select	@HasIncludeFilter = 1;
		if isjson(@Databases) = 1 and left(ltrim(translate(@Databases, nchar(9) + nchar(10) + nchar(13), N'   ')), 1) = N'['
			insert into #IncludeDatabases (DatabaseName, StandardizedName, ExactBytes)
				select	distinct convert(nvarchar(128), j.value), z.fn_StandardizeFileName(convert(nvarchar(128), j.value)), datalength(j.value)
				from openjson(@Databases) j
				where j.type = 1
					and datalength(j.value) > 0
					and datalength(j.value) <= 256;
		else
			insert into #IncludeDatabases (DatabaseName, StandardizedName, ExactBytes)
				select	distinct convert(nvarchar(128), trim(s.value)), z.fn_StandardizeFileName(convert(nvarchar(128), trim(s.value))), null
				from string_split(@Databases, N',') s
				where nullif(trim(s.value), N'') is not null
					and datalength(trim(s.value)) <= 256;
	end;

	if @ExcludedDatabases is not null
	begin
		select	@HasExcludeFilter = 1;
		if isjson(@ExcludedDatabases) = 1 and left(ltrim(translate(@ExcludedDatabases, nchar(9) + nchar(10) + nchar(13), N'   ')), 1) = N'['
			insert into #ExcludeDatabases (DatabaseName, StandardizedName, ExactBytes)
				select	distinct convert(nvarchar(128), j.value), z.fn_StandardizeFileName(convert(nvarchar(128), j.value)), datalength(j.value)
				from openjson(@ExcludedDatabases) j
				where j.type = 1
					and datalength(j.value) > 0
					and datalength(j.value) <= 256;
		else
			insert into #ExcludeDatabases (DatabaseName, StandardizedName, ExactBytes)
				select	distinct convert(nvarchar(128), trim(s.value)), z.fn_StandardizeFileName(convert(nvarchar(128), trim(s.value))), null
				from string_split(@ExcludedDatabases, N',') s
				where nullif(trim(s.value), N'') is not null
					and datalength(trim(s.value)) <= 256;
	end;

	if @TargetDatabaseName is not null
	begin
		if @TargetDatabaseName in (N'master', N'model', N'msdb', N'tempdb', N'distribution') 
			or db_id(@TargetDatabaseName) <= 4
			or @TargetDatabaseName = db_name() or exists (select 1 from #DistributorDatabases where DatabaseName = @TargetDatabaseName)
			throw 50000, 'System databases, replication distribution databases and the database hosting this procedure cannot be restore targets.', 1;

		if @HasExcludeFilter = 1 
			and exists (
							select	1
							from #ExcludeDatabases e
							where e.DatabaseName = @TargetDatabaseName
								and (e.ExactBytes is null or datalength(@TargetDatabaseName) = e.ExactBytes)
						)
			throw 50000, 'The requested destination database is excluded by @ExcludedDatabases.', 1;

		select	@DatabaseID = db_id(@TargetDatabaseName),
				@TargetStandardized = z.fn_StandardizeFileName(@TargetDatabaseName);
		select	@Continue = iif(state = 1 or is_in_standby = 1, 1, 0)
		from sys.databases
		where database_id = @DatabaseID;
		if @Continue = 1
			select	@SourceFamily = family_guid
			from sys.database_recovery_status
			where database_id = @DatabaseID;
	end;

	if nullif(trim(translate(@OtherRestoreOptions, nchar(9) + nchar(10) + nchar(11) + nchar(12) + nchar(13), N'     ')), N'') is null
		select	@OtherRestoreOptions = null;

	select	@IsUrl = iif(
				left(@BackupPath, 7) collate Latin1_General_100_CI_AS = N'http://'
				or left(@BackupPath, 8) collate Latin1_General_100_CI_AS = N'https://'
				or left(@BackupPath, 5) collate Latin1_General_100_CI_AS = N's3://',
				1, 0
			);

	if @IsLinux = 0
	begin
		if @IsUrl = 0
			select	@BackupPath = replace(@BackupPath, N'/', N'\');
		select	@DataFolder = replace(@DataFolder, N'/', N'\'),
				@LogFolder = replace(@LogFolder, N'/', N'\'),
				@StandbyFolder = replace(@StandbyFolder, N'/', N'\');
	end;

	if @RecoveryType = 'STANDBY' and @StandbyFolder is not null
		and not exists (select 1 from sys.dm_os_file_exists(@StandbyFolder) where file_is_a_directory = 1)
		throw 50000, 'The explicit StandbyFolder does not exist or is inaccessible.', 1;

	-- 1. Enumerate and decode backup files (remote URLs identify one single object).
	if @IsUrl = 0
	begin
		select	@IsFolder = file_is_a_directory, @FileExists = file_exists
		from sys.dm_os_file_exists(@BackupPath);
		if @IsFolder is null
			throw 50000, 'BackupPath is inaccessible.', 1;
		if @IsFolder = 0 and @FileExists = 0
			throw 50000, 'BackupPath does not identify an accessible file or folder.', 1;
	end;

	create table #RestoreFiles(FileID int identity(1,1) not null primary key, GroupID int, Path nvarchar(4000) collate Latin1_General_100_BIN2 not null, NormalizedPath nvarchar(4000) collate Latin1_General_100_BIN2, NormalizedPathHash varbinary(32), FileName nvarchar(4000) collate database_default, Prefix nvarchar(4000) collate database_default, SourceServerName nvarchar(128) collate database_default, SourceInstanceName nvarchar(128) collate database_default, DatabaseName nvarchar(128) collate database_default, BackupTime datetime2(7), BackupType smallint, Inspected bit not null default 0, LabelChecked bit not null default 0, ReadError nvarchar(2048) collate database_default);

	if @IsFolder = 1
		insert into #RestoreFiles (Path)
			select	distinct e.full_filesystem_path
			from sys.dm_os_enumerate_filesystem(@BackupPath, N'*') e
			where e.is_directory = 0;
	else
		insert into #RestoreFiles (Path)
			values (@BackupPath);

	if not exists (select 1 from #RestoreFiles)
		throw 50000, 'No backup files were found.', 1;

	update #RestoreFiles
		set FileName = right(replace(Path, N'\', N'/'), charindex(N'/', reverse(replace(Path, N'\', N'/')) + N'/') - 1),
			NormalizedPath = iif(@IsLinux = 1, Path, lower(replace(Path, N'/', N'\'))),
			NormalizedPathHash = hashbytes('SHA2_256', convert(nvarchar(4000), iif(@IsLinux = 1, Path, lower(replace(Path, N'/', N'\')))));

	update f
		set Prefix = n.Prefix,
			SourceServerName = n.SourceServerName,
			SourceInstanceName = n.SourceInstanceName,
			DatabaseName = n.DatabaseName,
			BackupTime = n.BackupTime,
			BackupType = n.BackupType
	from #RestoreFiles f
		cross apply z.fn_DecodeBackupFileName(f.FileName) n;

	-- Shared tables consumed by target planning and execution.
	create table #RestoreBackups(BackupID int identity(1,1) not null, FileID int not null, Position int not null, BackupType smallint not null, DatabaseName nvarchar(128) collate database_default, FamilyGUID uniqueidentifier, FirstFork uniqueidentifier, LastFork uniqueidentifier, ForkPointLSN numeric(25,0), FirstLSN numeric(25,0), LastLSN numeric(25,0), BackupSize numeric(20,0), BackupFinishDate datetime, BackupSetGUID uniqueidentifier, SoftwareVersionMajor int, IsDamaged bit, IsSnapshot bit, HasIncompleteMetaData bit, CheckpointLSN numeric(25,0), DifferentialBaseLSN numeric(25,0), DifferentialBaseGUID uniqueidentifier, IsCopyOnly bit, IsEligible bit not null default 0, primary key (FileID, BackupID));
	create index IX_RestoreBackups_FamilyGUID on #RestoreBackups (FamilyGUID, IsEligible, BackupType, LastFork, FirstLSN, LastLSN) include (FirstFork, BackupFinishDate, Position, BackupSetGUID, CheckpointLSN, DifferentialBaseGUID, DifferentialBaseLSN, IsCopyOnly, DatabaseName);
	create table #RestorePlannedPaths (DatabaseName nvarchar(128) collate database_default not null, Path nvarchar(4000) collate Latin1_General_100_BIN2 not null);
	create table #RestorePlan(Ordinal int not null, DatabaseName nvarchar(128) collate database_default not null, IsContinuation bit not null, BackupType varchar(10) collate database_default not null, BackupFile nvarchar(4000) collate database_default, Position int, FirstLSN numeric(25,0), LastLSN numeric(25,0), IsCopyOnly bit, Command nvarchar(max) collate database_default not null, primary key (DatabaseName, Ordinal));
	create table #RestoreTargetState(DatabaseName nvarchar(128) collate database_default not null primary key, FamilyGUID uniqueidentifier, InitialDatabaseID int, InitialState tinyint, InitialStandby bit, InitialCreateDate datetime, RecoveryType varchar(10) collate database_default, StandbyFile nvarchar(4000) collate database_default, TotalBackupSize numeric(20,0) not null default 0);
	create table #RestoreFileMap (DatabaseName nvarchar(128) collate database_default not null, FileID bigint not null, UniqueID uniqueidentifier, DestinationPath nvarchar(4000) collate Latin1_General_100_BIN2, NormalizedPath nvarchar(4000) collate Latin1_General_100_BIN2, AddedOrdinal int, primary key (DatabaseName, FileID));
	create table #Outcomes (OutcomeID int identity(1,1) not null primary key, DatabaseName nvarchar(128) collate database_default, SourceDatabaseName nvarchar(128) collate database_default, SourceFamilyGUID uniqueidentifier, Status varchar(20) collate database_default not null, LastLSN numeric(25,0), ErrorNumber int, ErrorMessage nvarchar(2048) collate database_default, BackupPath nvarchar(4000) collate Latin1_General_100_BIN2);

	-- 2. Discover backup headers newest-first per recognized group; unrecognized names run afterward.
	-- 2a. In folder scans, pre-skip recognized system, excluded, and automatic ONLINE/hosting files before reading headers.
	if @IsFolder = 1
	begin
		create table #PreSkipFiles (FileID int not null primary key, DatabaseName nvarchar(128) collate database_default not null, Reason nvarchar(200) collate database_default not null);

		insert into #PreSkipFiles (FileID, DatabaseName, Reason)
			select	f.FileID, f.DatabaseName, N'System and replication distribution database sources are excluded.'
			from #RestoreFiles f
			where f.Prefix is not null
				and (
					f.DatabaseName collate Latin1_General_100_CI_AS in (N'master', N'model', N'msdb', N'tempdb', N'distribution')
					or exists (select 1 from #DistributorDatabases d where d.DatabaseName = f.DatabaseName)
				);

		-- Pre-skip by @Databases unless continuing an explicit renamed target whose destination name itself matched @Databases.
		if @HasIncludeFilter = 1
			and (
				@TargetDatabaseName is null
				or @Continue = 0
				or not exists (
									select	1
									from #IncludeDatabases fi
									where fi.DatabaseName = @TargetDatabaseName
										and (fi.ExactBytes is null or datalength(@TargetDatabaseName) = fi.ExactBytes)
								)
			)
			insert into #PreSkipFiles (FileID, DatabaseName, Reason)
				select	f.FileID, f.DatabaseName, N'Excluded by @Databases filter.'
				from #RestoreFiles f
				where f.Prefix is not null
					and not exists (select 1 from #PreSkipFiles p where p.FileID = f.FileID)
					and not exists (
										select	1
										from #IncludeDatabases fi
										where (fi.DatabaseName = f.DatabaseName and (fi.ExactBytes is null or datalength(f.DatabaseName) = fi.ExactBytes))
											or fi.StandardizedName = f.DatabaseName
									);

		if @HasExcludeFilter = 1
			insert into #PreSkipFiles (FileID, DatabaseName, Reason)
				select	f.FileID, f.DatabaseName, N'Excluded by @ExcludedDatabases filter.'
				from #RestoreFiles f
				where f.Prefix is not null
					and not exists (select 1 from #PreSkipFiles p where p.FileID = f.FileID)
					and exists (
									select	1
									from #ExcludeDatabases fe
									where fe.DatabaseName = fe.StandardizedName
										and fe.DatabaseName = f.DatabaseName
										and (fe.ExactBytes is null or datalength(f.DatabaseName) = fe.ExactBytes)
								);

		if @TargetDatabaseName is null
		begin
			create table #OnlineDatabases (DatabaseName nvarchar(128) collate database_default not null primary key);
			insert into #OnlineDatabases (DatabaseName)
				select	d.name
				from sys.databases d
				where d.state <> 1
					and d.is_in_standby = 0
					and d.name = z.fn_StandardizeFileName(d.name);

			insert into #PreSkipFiles (FileID, DatabaseName, Reason)
				select	f.FileID, f.DatabaseName,
						iif(f.DatabaseName = db_name(),
							N'System databases, replication distribution databases and the database hosting this procedure are excluded.',
							N'Automatic restore does not replace ONLINE or unavailable destinations.')
				from #RestoreFiles f
				where f.Prefix is not null
					and not exists (select 1 from #PreSkipFiles p where p.FileID = f.FileID)
					and (
						f.DatabaseName = db_name()
						or exists (select 1 from #OnlineDatabases d where d.DatabaseName = f.DatabaseName)
					);
		end;

		if exists (select 1 from #PreSkipFiles)
		begin
			update f
				set Inspected = 1
			from #RestoreFiles f
				inner join #PreSkipFiles p on p.FileID = f.FileID;

			insert into #Outcomes (SourceDatabaseName, Status, ErrorMessage)
				select	distinct p.DatabaseName, 'Skipped', p.Reason
				from #PreSkipFiles p;
		end;
	end;

	-- 2b. Group remaining files by recognized prefix; prioritize matching groups for explicit target folder scans.
	create table #DiscoveryGroups(GroupID int identity(1,1) not null primary key, Prefix nvarchar(4000) collate database_default, DatabaseName nvarchar(128) collate database_default, Priority tinyint not null default 1, Processed bit not null default 0);
	insert into #DiscoveryGroups (Prefix, DatabaseName, Priority)
		select	Prefix, min(DatabaseName), 1
		from #RestoreFiles
		where Prefix is not null
			and Inspected = 0
		group by Prefix;
	insert into #DiscoveryGroups (Prefix, DatabaseName, Priority)
		select	null, null, 2
		where exists (select 1 from #RestoreFiles where Prefix is null and Inspected = 0);

	update f
		set GroupID = g.GroupID
	from #RestoreFiles f
		inner join #DiscoveryGroups g on f.Prefix = g.Prefix or (f.Prefix is null and g.Prefix is null)
	where f.Inspected = 0;

	create index IX_RestoreFiles_GroupID_Inspected_BackupTime on #RestoreFiles (GroupID, Inspected, BackupTime desc, FileID) include (Path);
	create index IX_RestoreFiles_NormalizedPathHash on #RestoreFiles (NormalizedPathHash) include (NormalizedPath);

	if @IsFolder = 1 and @TargetDatabaseName is not null
	begin
		if @Continue = 1 and @SourceFamily is not null and (select count(*) from #DiscoveryGroups where Prefix is not null) > 1
		begin
			select	top (1) @HintSourceName = bs.database_name
			from msdb.dbo.restorehistory rh
				inner join msdb.dbo.backupset bs on bs.backup_set_id = rh.backup_set_id
			where rh.destination_database_name = @TargetDatabaseName
				and bs.family_guid = @SourceFamily
			order by rh.restore_history_id desc;
			if @HintSourceName is not null
				select	@HintSourceStandardized = z.fn_StandardizeFileName(@HintSourceName);
		end;

		update #DiscoveryGroups
			set Priority = 0
		where Prefix is not null
			and (
				DatabaseName in (@TargetDatabaseName, @TargetStandardized)
				or (@HintSourceName is not null and DatabaseName in (@HintSourceName, @HintSourceStandardized))
			);
	end;

	-- 2c. Inspect files newest-first per group with cached per-family state and lazy route evaluation.
	create table #FamilyState(FamilyGUID uniqueidentifier not null primary key, DatabaseName nvarchar(128) collate database_default, Fork uniqueidentifier, NativeLSN numeric(25,0), NativeFork uniqueidentifier, NativeBaseGUID uniqueidentifier, NativeBaseLSN numeric(25,0), SkipSource bit not null default 0, FirstGroupID int not null, MultiGroup bit not null default 0, IsComplete bit not null default 0);
	create table #GroupFamilies (FamilyGUID uniqueidentifier not null primary key, EndLSN numeric(25,0));
	create table #DiscoveryRoutes (RouteID int identity(1,1) not null primary key, FamilyGUID uniqueidentifier, Fork uniqueidentifier, ReachedLSN numeric(25,0), BaseGUID uniqueidentifier, BaseLSN numeric(25,0), CanDiff bit not null, Processed bit not null default 0);

	while exists (select 1 from #DiscoveryGroups where Processed = 0) or @DiscoveryPass = 0
	begin
		if not exists (select 1 from #DiscoveryGroups where Processed = 0)
		begin
			-- Revisit only recognized groups with uninspected older files whose family also appeared in another group.
			select	@DiscoveryPass = 1;
			update g
				set Processed = 0
			from #DiscoveryGroups g
			where g.Prefix is not null
				and exists (select 1 from #RestoreFiles f where f.GroupID = g.GroupID and f.Inspected = 0)
				and exists (
								select	1
								from #RestoreBackups b
									inner join #RestoreFiles f on f.FileID = b.FileID
									inner join #FamilyState fs on fs.FamilyGUID = b.FamilyGUID
								where f.GroupID = g.GroupID
									and b.IsEligible = 1
									and fs.MultiGroup = 1
							);
			if @@rowcount = 0
				break;
		end;

		select	top (1) @GroupID = GroupID, @GroupPrefix = Prefix, @GroupPriority = Priority
		from #DiscoveryGroups
		where Processed = 0
		order by Priority, Prefix;

		update #DiscoveryGroups set Processed = 1 where GroupID = @GroupID;
		select	@GroupReadAny = 0;

		while 1 = 1
		begin
			-- Evaluate stopping condition only for recognized groups once at least one file was read (or on Pass 2 revisit).
			if @GroupPrefix is not null and (@GroupReadAny = 1 or @DiscoveryPass = 1)
			begin
				truncate table #GroupFamilies;
				insert into #GroupFamilies (FamilyGUID)
					select	distinct b.FamilyGUID
					from #RestoreBackups b
						inner join #RestoreFiles f on f.FileID = b.FileID
					where f.GroupID = @GroupID
						and b.IsEligible = 1;

				if exists (select 1 from #GroupFamilies)
				begin
					-- All families in this group are skipped (e.g., wrong continuation family or automatic ONLINE target).
					if not exists (
										select	1
										from #GroupFamilies gf
											inner join #FamilyState fs on fs.FamilyGUID = gf.FamilyGUID
										where fs.SkipSource = 0
									)
						break;

					-- Skip expensive route walks until every non-skipped family has a potential chain anchor.
					if not exists (
										select	1
										from #GroupFamilies gf
											inner join #FamilyState fs on fs.FamilyGUID = gf.FamilyGUID
										where fs.SkipSource = 0
											and (
												(
													fs.NativeFork is null
													and not exists (
																		select	1
																		from #RestoreBackups b
																		where b.FamilyGUID = fs.FamilyGUID
																			and b.BackupType = 1
																			and b.IsEligible = 1
																	)
												)
												or (
													fs.NativeFork is not null
													and fs.NativeLSN is not null
													and not exists (
																		select	1
																		from #RestoreBackups b
																		where b.FamilyGUID = fs.FamilyGUID
																			and b.LastFork = fs.NativeFork
																			and b.IsEligible = 1
																			and (
																				b.LastLSN <= fs.NativeLSN
																				or (b.BackupType = 2 and b.FirstFork = fs.NativeFork and b.FirstLSN <= fs.NativeLSN)
																			)
																	)
												)
											)
									)
					begin
						-- Refresh active recovery fork from the newest eligible FULL when initializing.
						update fs
							set Fork = coalesce(fs.NativeFork, a.LastFork, fs.Fork)
						from #FamilyState fs
							inner join #GroupFamilies gf on gf.FamilyGUID = fs.FamilyGUID
							outer apply (
								select	top (1) b.LastFork
								from #RestoreBackups b
								where b.FamilyGUID = fs.FamilyGUID
									and b.BackupType = 1
									and b.IsEligible = 1
								order by b.BackupFinishDate desc, b.Position desc
							) a
						where fs.SkipSource = 0;

						-- Compute target EndLSN per family (continuations never chase a newer FULL backup's LSN).
						update gf
							set EndLSN = case
									when fs.NativeFork is not null and fs.NativeLSN is not null then isnull(c.ContinuationEndLSN, fs.NativeLSN)
									else a.InitEndLSN
								end
						from #GroupFamilies gf
							inner join #FamilyState fs on fs.FamilyGUID = gf.FamilyGUID
							outer apply (
								select	max(b.LastLSN) InitEndLSN
								from #RestoreBackups b
								where b.FamilyGUID = fs.FamilyGUID
									and b.LastFork = fs.Fork
									and b.IsEligible = 1
							) a
							outer apply (
								select	max(b.LastLSN) ContinuationEndLSN
								from #RestoreBackups b
								where b.FamilyGUID = fs.FamilyGUID
									and b.FirstFork = fs.NativeFork
									and b.LastFork = fs.NativeFork
									and b.IsEligible = 1
									and b.LastLSN > fs.NativeLSN
									and (
										b.BackupType = 2
										or (
											b.BackupType = 5
											and fs.NativeBaseGUID is not null
											and b.DifferentialBaseGUID = fs.NativeBaseGUID
											and b.DifferentialBaseLSN = fs.NativeBaseLSN
											and (
												not exists (
																select	1
																from #RestoreBackups x
																where x.FamilyGUID = fs.FamilyGUID
																	and x.LastFork = fs.NativeFork
																	and x.IsEligible = 1
																	and x.LastLSN <= fs.NativeLSN
															)
												or exists (
																select	1
																from #RestoreBackups x
																where x.FamilyGUID = fs.FamilyGUID
																	and x.BackupType = 1
																	and x.IsEligible = 1
																	and x.FirstFork = fs.NativeFork
																	and x.LastFork = fs.NativeFork
																	and x.LastLSN = fs.NativeLSN
																	and x.BackupSetGUID = fs.NativeBaseGUID
																	and x.CheckpointLSN = fs.NativeBaseLSN
																	and x.IsCopyOnly = 0
															)
												or exists (
																select	1
																from sys.databases d
																	cross apply (
																		select	top (1) rh.restore_type, rh.recovery, rh.stop_at, rh.stop_at_mark_name, rh.stop_before, bs.type, bs.last_lsn, bs.is_copy_only
																		from msdb.dbo.restorehistory rh
																			inner join msdb.dbo.backupset bs on bs.backup_set_id = rh.backup_set_id
																		where rh.destination_database_name = d.name
																		order by rh.restore_history_id desc
																	) h
																where d.name collate database_default = coalesce(@TargetDatabaseName, fs.DatabaseName)
																	and h.restore_type = 'D'
																	and h.type = 'D'
																	and h.recovery = 0
																	and h.stop_at is null
																	and h.stop_at_mark_name is null
																	and isnull(h.stop_before, 0) = 0
																	and isnull(h.is_copy_only, 1) = 0
																	and h.last_lsn = fs.NativeLSN
															)
											)
										)
									)
							) c
						where fs.SkipSource = 0;

						truncate table #DiscoveryRoutes;
						insert into #DiscoveryRoutes (FamilyGUID, Fork, ReachedLSN, BaseGUID, BaseLSN, CanDiff)
							select	b.FamilyGUID, b.LastFork, b.LastLSN, b.BackupSetGUID, b.CheckpointLSN, iif(b.IsCopyOnly = 0, 1, 0)
							from #RestoreBackups b
								inner join #GroupFamilies gf on gf.FamilyGUID = b.FamilyGUID
								inner join #FamilyState fs on fs.FamilyGUID = b.FamilyGUID and fs.Fork = b.LastFork
							where b.BackupType = 1
								and b.IsEligible = 1
								and fs.SkipSource = 0
								and fs.NativeFork is null;

						insert into #DiscoveryRoutes (FamilyGUID, Fork, ReachedLSN, BaseGUID, BaseLSN, CanDiff)
							select	fs.FamilyGUID, fs.NativeFork, fs.NativeLSN, b.BackupSetGUID, b.CheckpointLSN, iif(b.IsCopyOnly = 0, 1, 0)
							from #GroupFamilies gf
								inner join #FamilyState fs on fs.FamilyGUID = gf.FamilyGUID
								outer apply (
									select	top (1) b.BackupSetGUID, b.CheckpointLSN, b.IsCopyOnly
									from #RestoreBackups b
									where b.FamilyGUID = fs.FamilyGUID
										and b.BackupType = 1
										and b.IsEligible = 1
										and b.LastFork = fs.NativeFork
										and b.LastLSN = fs.NativeLSN
										and b.BackupSetGUID = fs.NativeBaseGUID
										and b.CheckpointLSN = fs.NativeBaseLSN
									order by b.BackupFinishDate desc, b.Position desc
								) b
							where fs.SkipSource = 0
								and fs.NativeLSN is not null
								and fs.NativeFork is not null;

						-- Keep full/log and full/differential/log alternatives separate; never apply a differential after a log.
						insert into #DiscoveryRoutes (FamilyGUID, Fork, ReachedLSN, CanDiff)
							select	r.FamilyGUID, r.Fork, b.LastLSN, 0
							from #DiscoveryRoutes r
								inner join #RestoreBackups b
									on b.FamilyGUID = r.FamilyGUID
									and b.FirstFork = r.Fork
									and b.LastFork = r.Fork
									and b.DifferentialBaseGUID = r.BaseGUID
									and b.DifferentialBaseLSN = r.BaseLSN
							where r.CanDiff = 1
								and b.BackupType = 5
								and b.IsEligible = 1
								and b.LastLSN > r.ReachedLSN;

						while exists (select 1 from #DiscoveryRoutes where Processed = 0)
						begin
							select	top (1) @DiscoveryRoute = RouteID, @DiscoveryFamily = FamilyGUID, @DiscoveryFork = Fork, @DiscoveryLSN = ReachedLSN
							from #DiscoveryRoutes
							where Processed = 0
							order by RouteID;

							while 1 = 1
							begin
								select	@DiscoveryEnd = max(LastLSN)
								from #RestoreBackups
								where FamilyGUID = @DiscoveryFamily
									and IsEligible = 1
									and BackupType = 2
									and FirstFork = @DiscoveryFork
									and LastFork = @DiscoveryFork
									and FirstLSN <= @DiscoveryLSN
									and LastLSN > @DiscoveryLSN;
								if @DiscoveryEnd is null
									break;
								select	@DiscoveryLSN = @DiscoveryEnd;
							end;
							update #DiscoveryRoutes set ReachedLSN = @DiscoveryLSN, Processed = 1 where RouteID = @DiscoveryRoute;
						end;

						update fs
							set IsComplete = iif(
								exists (
											select	1
											from #DiscoveryRoutes r
											where r.FamilyGUID = fs.FamilyGUID
												and r.Fork = fs.Fork
												and r.ReachedLSN >= gf.EndLSN
										), 1, 0)
						from #FamilyState fs
							inner join #GroupFamilies gf on gf.FamilyGUID = fs.FamilyGUID
						where fs.SkipSource = 0;

						if not exists (
											select	1
											from #GroupFamilies gf
												inner join #FamilyState fs on fs.FamilyGUID = gf.FamilyGUID
											where fs.SkipSource = 0
												and fs.IsComplete = 0
										)
							break;
					end;
				end;
			end;

			select	@FileID = null;
			select	top (1) @FileID = FileID, @Path = Path
			from #RestoreFiles
			where GroupID = @GroupID
				and Inspected = 0
			order by BackupTime desc, Path desc;
			if @FileID is null
				break;

			select	@GroupReadAny = 1;
			begin try
				select	@HeaderJson = null;
				exec z.usp_ReadBackupHeader @BackupFile = @Path, @HeaderJson = @HeaderJson output, @ReturnResult = 0;
				insert into #RestoreBackups (FileID, Position, BackupType, DatabaseName, FamilyGUID, FirstFork, LastFork, ForkPointLSN, FirstLSN, LastLSN, BackupSize, BackupFinishDate, BackupSetGUID, SoftwareVersionMajor, IsDamaged, IsSnapshot, HasIncompleteMetaData, CheckpointLSN, DifferentialBaseLSN, DifferentialBaseGUID, IsCopyOnly)
					select	@FileID, Position, BackupType, DatabaseName, FamilyGUID, FirstRecoveryForkID, RecoveryForkID, ForkPointLSN, FirstLSN, LastLSN, BackupSize,
							BackupFinishDate, BackupSetGUID, SoftwareVersionMajor, IsDamaged, IsSnapshot, HasIncompleteMetaData,
							CheckpointLSN, DifferentialBaseLSN, DifferentialBaseGUID, IsCopyOnly
					from z.fn_DecodeBackupHeader(@HeaderJson);

				if not exists (select 1 from #RestoreBackups where FileID = @FileID)
					throw 50000, 'The input file contains no readable backup sets.', 1;

				if not exists (
									select	1
									from #RestoreBackups b
									where b.FileID = @FileID
										and (
											b.DatabaseName is null
											or (
												b.DatabaseName collate Latin1_General_100_CI_AS not in (N'master', N'model', N'msdb', N'tempdb', N'distribution')
												and not exists (select 1 from #DistributorDatabases d where d.DatabaseName = b.DatabaseName)
											)
										)
								)
				begin
					insert into #Outcomes (SourceDatabaseName, SourceFamilyGUID, Status, ErrorMessage)
						select	distinct b.DatabaseName, b.FamilyGUID, 'Skipped', N'System and replication distribution database sources are excluded.'
						from #RestoreBackups b
						where b.FileID = @FileID
							and not exists (
												select	1
												from #Outcomes o
												where o.Status = 'Skipped'
													and o.SourceDatabaseName = b.DatabaseName
													and (o.SourceFamilyGUID = b.FamilyGUID or (o.SourceFamilyGUID is null and b.FamilyGUID is null))
											);
					delete #RestoreBackups where FileID = @FileID;
				end
				else
				begin
					update #RestoreBackups
						set IsEligible = 1
					where FileID = @FileID
						and BackupType in (1, 2, 5)
						and DatabaseName is not null
						and FamilyGUID is not null
						and BackupFinishDate is not null
						and BackupSetGUID is not null
						and FirstLSN is not null
						and LastLSN is not null
						and FirstLSN < LastLSN
						and FirstFork is not null
						and LastFork = FirstFork
						and ForkPointLSN is null
						and isnull(IsDamaged, 1) = 0
						and isnull(IsSnapshot, 1) = 0
						and isnull(HasIncompleteMetaData, 1) = 0;

					if exists (select 1 from #RestoreBackups where FileID = @FileID and IsEligible = 0)
						insert into #Outcomes (Status, ErrorMessage, BackupPath)
							values ('Ignored', N'Unsupported or invalid backup sets were excluded from source and endpoint selection.', @Path);

					-- Mark existing families that now span multiple groups; cache target state once for brand-new families.
					update fs
						set MultiGroup = 1,
							IsComplete = 0
					from #FamilyState fs
					where fs.FirstGroupID <> @GroupID
						and exists (select 1 from #RestoreBackups b where b.FileID = @FileID and b.IsEligible = 1 and b.FamilyGUID = fs.FamilyGUID);

					if exists (select 1 from #RestoreBackups b where b.FileID = @FileID and b.IsEligible = 1 and not exists (select 1 from #FamilyState fs where fs.FamilyGUID = b.FamilyGUID))
					begin
						;with NewFamilies as
						(
							select	b.FamilyGUID, b.DatabaseName, b.LastFork,
									row_number() over (partition by b.FamilyGUID order by b.BackupFinishDate desc, b.Position desc) RowNum
							from #RestoreBackups b
							where b.FileID = @FileID
								and b.IsEligible = 1
								and not exists (select 1 from #FamilyState fs where fs.FamilyGUID = b.FamilyGUID)
						)
						insert into #FamilyState (FamilyGUID, DatabaseName, Fork, NativeLSN, NativeFork, NativeBaseGUID, NativeBaseLSN, SkipSource, FirstGroupID)
							select	nf.FamilyGUID, nf.DatabaseName, coalesce(r.recovery_fork_guid, nf.LastFork),
									n.RedoLSN, r.recovery_fork_guid, n.BaseGUID, n.BaseLSN,
									iif(
										(@TargetDatabaseName is null and d.database_id is not null and d.state <> 1 and d.is_in_standby = 0)
										or (@TargetDatabaseName is not null and @Continue = 1 and @SourceFamily is not null and nf.FamilyGUID <> @SourceFamily),
										1, 0
									),
									@GroupID
							from NewFamilies nf
								left join sys.databases d on d.name collate database_default = coalesce(@TargetDatabaseName, nf.DatabaseName)
								left join sys.database_recovery_status r
									on r.database_id = d.database_id
									and r.family_guid = nf.FamilyGUID
									and (d.state = 1 or d.is_in_standby = 1)
								outer apply (
									select	min(mf.redo_start_lsn) RedoLSN,
											max(iif(mf.file_id = 1, mf.differential_base_guid, null)) BaseGUID,
											max(iif(mf.file_id = 1, mf.differential_base_lsn, null)) BaseLSN
									from sys.master_files mf
									where mf.database_id = r.database_id
										and mf.type = 0
								) n
							where nf.RowNum = 1;

						-- STANDBY can lack native redo metadata; fall back to the latest compatible unrecovered restore record once per family.
						update fs
							set NativeLSN = h.last_lsn
						from #FamilyState fs
							inner join sys.databases d on d.name collate database_default = coalesce(@TargetDatabaseName, fs.DatabaseName) and d.is_in_standby = 1
							cross apply (
								select	top (1) b.last_lsn, b.family_guid, b.last_recovery_fork_guid, b.type,
										r.restore_type, r.recovery, r.stop_at, r.stop_at_mark_name, r.stop_before, r.restore_date
								from msdb.dbo.restorehistory r
									inner join msdb.dbo.backupset b on b.backup_set_id = r.backup_set_id
								where r.destination_database_name = d.name
								order by r.restore_history_id desc
							) h
						where fs.FirstGroupID = @GroupID
							and fs.NativeFork is not null
							and fs.NativeLSN is null
							and h.family_guid = fs.FamilyGUID
							and h.last_recovery_fork_guid = fs.NativeFork
							and h.restore_type in ('D', 'I', 'L')
							and h.recovery = 0
							and h.stop_at is null
							and h.stop_at_mark_name is null
							and isnull(h.stop_before, 0) = 0
							and h.restore_date is not null
							and (h.type = 'D' or h.restore_date >= d.create_date);
					end;
				end;
			end try
			begin catch
				update #RestoreBackups set IsEligible = 0 where FileID = @FileID;
				update #RestoreFiles set ReadError = error_message() where FileID = @FileID;
				insert into #Outcomes (Status, ErrorNumber, ErrorMessage, BackupPath)
					values ('Failed', error_number(), error_message(), @Path);
			end catch;
			update #RestoreFiles set Inspected = 1 where FileID = @FileID;
		end;

		-- For explicit target folder scans, stop once all priority-matching groups are done and a unique target source is complete.
		if @DiscoveryPass = 0 and @IsFolder = 1 and @TargetDatabaseName is not null and @GroupPriority = 0
			and not exists (select 1 from #DiscoveryGroups where Processed = 0 and Priority = 0)
			and not exists (select 1 from #DiscoveryGroups where Processed = 0 and Prefix is null)
		begin
			if @Continue = 1 and @SourceFamily is not null
				and exists (select 1 from #FamilyState where FamilyGUID = @SourceFamily and IsComplete = 1)
				break;

			if @Continue = 0
				and (
					select	count(*)
					from #FamilyState fs
					where fs.IsComplete = 1
						and exists (select 1 from #RestoreBackups b where b.FamilyGUID = fs.FamilyGUID and b.BackupType = 1 and b.IsEligible = 1)
						and (
							fs.DatabaseName = @TargetDatabaseName
							or exists (select 1 from #RestoreBackups b where b.FamilyGUID = fs.FamilyGUID and b.IsEligible = 1 and b.DatabaseName = @TargetDatabaseName)
						)
				) = 1
				break;
		end;
	end;

	-- 3. Resolve eligible source families and build per-target restore plans.
	create table #Sources (FamilyGUID uniqueidentifier not null primary key, DatabaseName nvarchar(128) collate database_default not null, HasFull bit not null, Processed bit not null default 0);
	;with s as
	(
		select	FamilyGUID, DatabaseName,
				row_number() over (partition by FamilyGUID order by BackupFinishDate desc, BackupSetGUID, DatabaseName, Position desc) RowNumber
		from #RestoreBackups
		where IsEligible = 1
	)
	insert into #Sources (FamilyGUID, DatabaseName, HasFull)
		select	s.FamilyGUID, s.DatabaseName,
				convert(bit, iif(exists (select 1 from #RestoreBackups b where b.FamilyGUID = s.FamilyGUID and b.BackupType = 1 and b.IsEligible = 1), 1, 0))
		from s
		where RowNumber = 1;

	delete s
	output	deleted.DatabaseName, deleted.FamilyGUID, 'Skipped', N'System and replication distribution database sources are excluded.'
	into #Outcomes (SourceDatabaseName, SourceFamilyGUID, Status, ErrorMessage)
	from #Sources s
	where s.DatabaseName collate Latin1_General_100_CI_AS in (N'master', N'model', N'msdb', N'tempdb', N'distribution')
		or exists (select 1 from #DistributorDatabases d where d.DatabaseName = s.DatabaseName);

	if @HasIncludeFilter = 1
		delete s
		output	deleted.DatabaseName, deleted.FamilyGUID, 'Skipped', N'Excluded by @Databases filter.'
		into #Outcomes (SourceDatabaseName, SourceFamilyGUID, Status, ErrorMessage)
		from #Sources s
		where not exists (
								select	1
								from #IncludeDatabases f
								where (f.DatabaseName = s.DatabaseName and (f.ExactBytes is null or datalength(s.DatabaseName) = f.ExactBytes))
									or exists (
													select	1
													from #RestoreBackups b
													where b.FamilyGUID = s.FamilyGUID
														and b.IsEligible = 1
														and b.DatabaseName = f.DatabaseName
														and (f.ExactBytes is null or datalength(b.DatabaseName) = f.ExactBytes)
												)
									or (
										@TargetDatabaseName is not null
										and exists (
														select	1
														from sys.databases d
															inner join sys.database_recovery_status r on r.database_id = d.database_id
														where r.family_guid = s.FamilyGUID
															and (d.state = 1 or d.is_in_standby = 1)
															and d.name collate database_default = @TargetDatabaseName
															and d.name collate database_default = f.DatabaseName
															and (f.ExactBytes is null or datalength(d.name) = f.ExactBytes)
													)
									)
							);

	if @HasExcludeFilter = 1
		delete s
		output	deleted.DatabaseName, deleted.FamilyGUID, 'Skipped', N'Excluded by @ExcludedDatabases filter.'
		into #Outcomes (SourceDatabaseName, SourceFamilyGUID, Status, ErrorMessage)
		from #Sources s
		where exists (
							select	1
							from #ExcludeDatabases f
							where (f.DatabaseName = s.DatabaseName and (f.ExactBytes is null or datalength(s.DatabaseName) = f.ExactBytes))
								or exists (
												select	1
												from #RestoreBackups b
												where b.FamilyGUID = s.FamilyGUID
													and b.IsEligible = 1
													and b.DatabaseName = f.DatabaseName
													and (f.ExactBytes is null or datalength(b.DatabaseName) = f.ExactBytes)
											)
								or (
									@TargetDatabaseName is not null
									and exists (
													select	1
													from sys.databases d
														inner join sys.database_recovery_status r on r.database_id = d.database_id
													where r.family_guid = s.FamilyGUID
														and (d.state = 1 or d.is_in_standby = 1)
														and d.name collate database_default = @TargetDatabaseName
														and d.name collate database_default = f.DatabaseName
														and (f.ExactBytes is null or datalength(d.name) = f.ExactBytes)
												)
								)
						);

	if @TargetDatabaseName is not null
	begin
		begin try
			if @Continue = 0 or @SourceFamily is null
			begin
				if exists (
								select	1
								from #Outcomes o
								where o.Status = 'Failed'
									and not exists (select 1 from #RestoreBackups b inner join #RestoreFiles f on f.FileID = b.FileID where f.Path = o.BackupPath)
							)
					throw 50000, 'Unreadable backup identity prevents proving an unambiguous initialization source.', 1;

				select	@EligibleSources = count(*),
						@SourceFamilyText = min(convert(nvarchar(36), FamilyGUID))
				from #Sources
				where HasFull = 1;

				if @EligibleSources > 1
				begin
					-- In a multi-database folder or media set, match the requested target database name directly.
					select	@EligibleSources = count(*),
							@SourceFamilyText = min(convert(nvarchar(36), s.FamilyGUID))
					from #Sources s
					where s.HasFull = 1
						and (
							s.DatabaseName = @TargetDatabaseName
							or exists (
											select	1
											from #RestoreBackups b
											where b.FamilyGUID = s.FamilyGUID
												and b.IsEligible = 1
												and b.DatabaseName = @TargetDatabaseName
										)
						);
					if @EligibleSources <> 1
						throw 50000, 'Multiple restorable source database families are ambiguous for the requested destination.', 1;
					select	@SourceFamily = convert(uniqueidentifier, @SourceFamilyText);
				end
				else if @EligibleSources = 1
					select	@SourceFamily = convert(uniqueidentifier, @SourceFamilyText);
				else
					throw 50000, 'A usable full backup is required to initialize or replace the destination.', 1;
			end;

			if not exists (select 1 from #Sources where FamilyGUID = @SourceFamily)
				throw 50000, 'No available backup source matches the destination database family.', 1;

			-- Known foreign media failures do not invalidate the selected source; unknown identities stay visible.
			update o
				set Status = 'Ignored'
			from #Outcomes o
			where o.Status = 'Failed'
				and exists (select 1 from #RestoreBackups b inner join #RestoreFiles f on f.FileID = b.FileID where f.Path = o.BackupPath)
				and not exists (select 1 from #RestoreBackups b inner join #RestoreFiles f on f.FileID = b.FileID where f.Path = o.BackupPath and b.FamilyGUID = @SourceFamily);

			select	@SourceName = DatabaseName
			from #Sources
			where FamilyGUID = @SourceFamily;

			exec z.usp_RestoreDatabaseGeneratePlan	@BackupPath = @BackupPath, @TargetDatabaseName = @TargetDatabaseName,
													@RecoveryType = @RecoveryType, @ReplaceExisting = @ReplaceExisting, @OtherRestoreOptions = @OtherRestoreOptions,
													@DataFolder = @DataFolder, @LogFolder = @LogFolder, @StandbyFolder = @StandbyFolder,
													@UseDefaultFolder = @UseDefaultFolder, @ShowPlan = @ShowPlan, @DropConnections = @DropConnections,
													@SourceFamilyGUID = @SourceFamily, @Outcome = @Outcome output, @ReachedLSN = @ReachedLSN output;

			insert into #Outcomes (DatabaseName, SourceDatabaseName, SourceFamilyGUID, Status, LastLSN)
				values (@TargetDatabaseName, @SourceName, @SourceFamily, @Outcome, @ReachedLSN);
		end try
		begin catch
			if @ShowPlan = 0
			begin
				select	@StepEndTime = sysutcdatetime(), @ErrorNumber = error_number(), @ErrorMessage = left(error_message(), 512);
				insert into z.BackupRestoreHistory (BatchID, Operation, DatabaseName, SourceDatabaseName, RecoveryType, BackupFile, StartTime, EndTime, DurationMs, Status, ErrorNumber, ErrorMessage)
					values (@RunBatchID, 'Restore', @TargetDatabaseName, @SourceName, @RecoveryType, iif(@IsFolder = 0, left(@BackupPath, 1024), null), @InitStartTime, @StepEndTime, datediff_big(millisecond, @InitStartTime, @StepEndTime), 'Failed', @ErrorNumber, @ErrorMessage);
			end;
			throw;
		end catch;
	end
	else
	begin
		while exists (select 1 from #Sources where Processed = 0)
		begin
			select	top (1) @SourceFamily = FamilyGUID, @TargetName = DatabaseName, @SourceName = DatabaseName, @Outcome = null, @ReachedLSN = null
			from #Sources
			where Processed = 0
			order by DatabaseName, FamilyGUID;

			update #Sources set Processed = 1 where FamilyGUID = @SourceFamily;
			begin try
				if (select count(*) from #Sources where DatabaseName = @TargetName) > 1
					throw 50000, 'Different source families share a destination database name; automatic restore is ambiguous.', 1;

				-- Reuse a unique existing source-name alias after a source rename; never invent a second secondary.
				select	@AliasTargets = count(*),
						@AliasName = min(d.name)
				from sys.databases d
					inner join sys.database_recovery_status r on r.database_id = d.database_id
				where r.family_guid = @SourceFamily
					and (d.state = 1 or d.is_in_standby = 1)
					and exists (select 1 from #RestoreBackups b where b.FamilyGUID = @SourceFamily and b.DatabaseName = d.name collate database_default);

				if @AliasTargets > 1
					throw 50000, 'Several source-name aliases already have continuation targets for this family.', 1;
				if @AliasTargets = 0 and db_id(@TargetName) is null
					and exists (
									select	1
									from sys.databases d
										inner join sys.database_recovery_status r on r.database_id = d.database_id
									where r.family_guid = @SourceFamily
										and (d.state = 1 or d.is_in_standby = 1)
								)
					throw 50000, 'A same-family continuation target exists outside the known source names; specify its destination explicitly.', 1;
				if @AliasTargets = 1
					select	@TargetName = @AliasName;

				select	@DatabaseID = db_id(@TargetName), @State = null, @IsStandby = 0, @IsDistributor = 0;
				select	@State = state, @IsStandby = is_in_standby, @IsDistributor = is_distributor
				from sys.databases
				where database_id = @DatabaseID;

				if @TargetName = db_name() or @DatabaseID <= 4 or @TargetName collate Latin1_General_100_CI_AS = N'distribution' or @IsDistributor = 1
					insert into #Outcomes (DatabaseName, SourceDatabaseName, SourceFamilyGUID, Status, ErrorMessage)
						values (@TargetName, @SourceName, @SourceFamily, 'Skipped', N'System databases, replication distribution databases and the database hosting this procedure are excluded.');
				else if @DatabaseID is not null and isnull(@State, -1) <> 1 and @IsStandby = 0
					insert into #Outcomes (DatabaseName, SourceDatabaseName, SourceFamilyGUID, Status, ErrorMessage)
						values (@TargetName, @SourceName, @SourceFamily, 'Skipped', N'Automatic restore does not replace ONLINE or unavailable destinations.');
				else if @DatabaseID is null and exists (select 1 from #Sources where FamilyGUID = @SourceFamily and HasFull = 0)
					insert into #Outcomes (DatabaseName, SourceDatabaseName, SourceFamilyGUID, Status, ErrorMessage)
						values (@TargetName, @SourceName, @SourceFamily, 'Deferred', N'A full backup is needed to initialize this database.');
				else
				begin
					exec z.usp_RestoreDatabaseGeneratePlan	@BackupPath = @BackupPath, @TargetDatabaseName = @TargetName,
															@RecoveryType = @RecoveryType, @ReplaceExisting = 0, @OtherRestoreOptions = @OtherRestoreOptions,
															@DataFolder = @DataFolder, @LogFolder = @LogFolder, @StandbyFolder = @StandbyFolder,
															@UseDefaultFolder = @UseDefaultFolder, @ShowPlan = @ShowPlan, @DropConnections = @DropConnections,
															@SourceFamilyGUID = @SourceFamily, @Outcome = @Outcome output, @ReachedLSN = @ReachedLSN output;

					insert into #Outcomes (DatabaseName, SourceDatabaseName, SourceFamilyGUID, Status, LastLSN)
						values (@TargetName, @SourceName, @SourceFamily, @Outcome, @ReachedLSN);
				end;
			end try
			begin catch
				delete #RestorePlan where DatabaseName = @TargetName;
				delete #RestoreTargetState where DatabaseName = @TargetName;
				delete #RestoreFileMap where DatabaseName = @TargetName;
				delete #RestorePlannedPaths where DatabaseName = @TargetName;
				insert into #Outcomes (DatabaseName, SourceDatabaseName, SourceFamilyGUID, Status, ErrorNumber, ErrorMessage)
					values (@TargetName, @SourceName, @SourceFamily, 'Failed', error_number(), error_message());
			end catch;
		end;
	end;

	if not exists (select 1 from #Sources) and not exists (select 1 from #Outcomes where Status in ('Skipped', 'Failed'))
		insert into #Outcomes (Status, ErrorNumber, ErrorMessage)
			values ('Failed', 50000, N'No eligible database backup sources were found.');

	if @ShowPlan = 1
	begin
		select	DatabaseName, SourceDatabaseName, SourceFamilyGUID, Status, LastLSN, ErrorNumber, ErrorMessage, BackupPath
		from #Outcomes
		order by OutcomeID;
		return;
	end;

	-- 4. Execute saved restore plans, record all steps and failures in z.BackupRestoreHistory, and raise on any error.
	declare	@MinHistoryID bigint = datediff_big(second, '19000101', dateadd(second, -10, getutcdate())) * 268435456,
			@InitialDatabaseID int, @InitialState tinyint, @InitialStandby bit, @InitialCreateDate datetime,
			@TargetFamily uniqueidentifier, @TargetRecoveryType varchar(10), @StandbyFile nvarchar(4000),
			@ExecutableTargetCount int = 0, @IsParallel bit = 0,
			@ActionID uniqueidentifier, @TaskPrefix sysname, @TaskOrdinal int = 0, @TaskName nvarchar(128),
			@BodySql nvarchar(max), @TaskDDL nvarchar(max), @HasSingleUser bit, @AccessModeCommand nvarchar(max),
			@TargetLiteral nvarchar(max), @SourceLiteral nvarchar(max), @BatchIDLiteral nvarchar(64),
			@RecoveryLiteral nvarchar(30), @StandbyLiteral nvarchar(max), @FamilyLiteral nvarchar(64),
			@CreateDateLiteral nvarchar(64), @PhysicalNormalizedExpr nvarchar(128),
			@StepOrdinal int, @StepType varchar(10), @StepFile nvarchar(4000), @StepFileLiteral nvarchar(max),
			@StepIsCopyOnly bit, @StepIsCopyOnlyLiteral nvarchar(4), @StepCommand nvarchar(max),
			@MapFileID bigint, @MapUniqueID uniqueidentifier, @MapNormalizedPath nvarchar(4000), @MapAddedOrdinal int;

	select	@BatchIDLiteral = N'''' + convert(nvarchar(36), @RunBatchID) + N'''',
			@PhysicalNormalizedExpr = iif(@IsLinux = 1, N'f.physical_name', N'lower(replace(f.physical_name, N''/'', N''\''))');

	-- Verify unchanged identity for zero-command targets inline without creating WorkerPool tasks.
	declare cNoOpTargets cursor local fast_forward for
		select	o.OutcomeID, o.DatabaseName, o.SourceDatabaseName,
				s.InitialDatabaseID, s.InitialState, s.InitialStandby, s.InitialCreateDate
		from #Outcomes o
			inner join #RestoreTargetState s on s.DatabaseName = o.DatabaseName
		where o.Status in ('Initialized', 'Advanced', 'AlreadyCurrent')
			and not exists (select 1 from #RestorePlan p where p.DatabaseName = o.DatabaseName)
		order by o.OutcomeID;
	open cNoOpTargets;
	fetch next from cNoOpTargets into @ExecutionOutcomeID, @TargetName, @ExecSourceName, @InitialDatabaseID, @InitialState, @InitialStandby, @InitialCreateDate;
	while @@fetch_status = 0
	begin
		begin try
			if isnull(db_id(@TargetName), -1) <> isnull(@InitialDatabaseID, -1)
				or exists (
								select	1
								from sys.databases
								where database_id = @InitialDatabaseID
									and (state <> @InitialState or is_in_standby <> @InitialStandby or create_date <> @InitialCreateDate)
							)
				throw 50000, 'The destination changed while the restore plan was being built; run the procedure again.', 1;
		end try
		begin catch
			select	@StepEndTime = sysutcdatetime(), @ErrorNumber = error_number(), @ErrorMessage = left(error_message(), 512);
			update #Outcomes
				set Status = 'Failed', LastLSN = null, ErrorNumber = @ErrorNumber, ErrorMessage = error_message()
			where OutcomeID = @ExecutionOutcomeID;
			insert into z.BackupRestoreHistory (BatchID, Operation, DatabaseName, SourceDatabaseName, RecoveryType, StartTime, EndTime, DurationMs, Status, ErrorNumber, ErrorMessage)
				values (@RunBatchID, 'Restore', @TargetName, @ExecSourceName, @RecoveryType, @InitStartTime, @StepEndTime, datediff_big(millisecond, @InitStartTime, @StepEndTime), 'Failed', @ErrorNumber, @ErrorMessage);
			if @TargetDatabaseName is not null
				throw;
		end catch;
		fetch next from cNoOpTargets into @ExecutionOutcomeID, @TargetName, @ExecSourceName, @InitialDatabaseID, @InitialState, @InitialStandby, @InitialCreateDate;
	end;
	close cNoOpTargets;
	deallocate cNoOpTargets;

	create table #RestoreExecutableTargets
	(
		OutcomeID int not null primary key,
		DatabaseName nvarchar(128) collate database_default not null,
		SourceDatabaseName nvarchar(128) collate database_default,
		TotalBackupSize numeric(20,0) not null,
		ExpectedStepCount int not null
	);

	insert into #RestoreExecutableTargets (OutcomeID, DatabaseName, SourceDatabaseName, TotalBackupSize, ExpectedStepCount)
		select	o.OutcomeID, o.DatabaseName, o.SourceDatabaseName, s.TotalBackupSize,
				(select count(*) from #RestorePlan p where p.DatabaseName = o.DatabaseName and p.BackupType in ('FULL', 'DIFF', 'LOG', 'FINALIZE'))
		from #Outcomes o
			inner join #RestoreTargetState s on s.DatabaseName = o.DatabaseName
		where o.Status in ('Initialized', 'Advanced', 'AlreadyCurrent')
			and exists (select 1 from #RestorePlan p where p.DatabaseName = o.DatabaseName);
	select	@ExecutableTargetCount = @@rowcount;

	if @ExecutableTargetCount > 0
	begin
		select	@IsParallel = iif(@Threads > 1 and @ExecutableTargetCount > 1, 1, 0);

		if @IsParallel = 1
		begin
			if z.fn_IsSQLAgentRunning() <> 1
				throw 50000, 'SQL Server Agent is not running or is not visible to this caller.', 1;

			exec z.usp_WorkerPoolGetNames @ActionID = @ActionID output, @TaskProcedurePrefix = @TaskPrefix output;
		end;

		begin try
			declare cExecuteTargets cursor local fast_forward for
				select	t.OutcomeID, t.DatabaseName, t.SourceDatabaseName,
						s.FamilyGUID, s.InitialDatabaseID, s.InitialState, s.InitialStandby, s.InitialCreateDate, s.RecoveryType, s.StandbyFile
				from #RestoreExecutableTargets t
					inner join #RestoreTargetState s on s.DatabaseName = t.DatabaseName
				order by iif(@IsParallel = 1, 0, t.OutcomeID) asc, t.TotalBackupSize desc, t.DatabaseName asc, t.OutcomeID asc;
			open cExecuteTargets;
			fetch next from cExecuteTargets into @ExecutionOutcomeID, @TargetName, @ExecSourceName, @TargetFamily, @InitialDatabaseID, @InitialState, @InitialStandby, @InitialCreateDate, @TargetRecoveryType, @StandbyFile;
			while @@fetch_status = 0
			begin
				select	@TargetLiteral = N'N''' + replace(@TargetName, N'''', N'''''') + N'''',
						@SourceLiteral = iif(@ExecSourceName is null, N'null', N'N''' + replace(@ExecSourceName, N'''', N'''''') + N''''),
						@RecoveryLiteral = N'''' + replace(@TargetRecoveryType, N'''', N'''''') + N'''',
						@StandbyLiteral = iif(@StandbyFile is null, N'null', N'N''' + replace(@StandbyFile, N'''', N'''''') + N''''),
						@FamilyLiteral = iif(@TargetFamily is null, N'null', N'''' + convert(nvarchar(36), @TargetFamily) + N''''),
						@CreateDateLiteral = iif(@InitialCreateDate is null, N'null', N'convert(datetime, N''' + convert(nvarchar(23), @InitialCreateDate, 121) + N''', 121)'),
						@AccessModeCommand = null,
						@HasSingleUser = 0;

				select	@AccessModeCommand = Command
				from #RestorePlan
				where DatabaseName = @TargetName
					and BackupType = 'ACCESSMODE';

				if exists (select 1 from #RestorePlan where DatabaseName = @TargetName and BackupType = 'SINGLEUSER')
					select	@HasSingleUser = 1;

				select	@BodySql = convert(nvarchar(max), N'set nocount, xact_abort on;
declare	@StepStartTime datetime2(3) = sysutcdatetime(), @StepEndTime datetime2(3),
		@StepType varchar(10), @StepFile nvarchar(4000), @StepIsCopyOnly bit, @Sql nvarchar(max),
		@StepErrorNumber int, @StepErrorMessage nvarchar(512);');

				if @HasSingleUser = 1
				begin
					select	@BodySql += N'
declare	@AccessChanged bit = 0, @AccessCreateDate datetime = ' + @CreateDateLiteral + N';
create table #RestoreExecutionState
(
	StateID tinyint not null primary key check (StateID = 1),
	AccessChanged bit not null,
	AccessCreateDate datetime
);
insert #RestoreExecutionState (StateID, AccessChanged, AccessCreateDate)
	values (1, 0, @AccessCreateDate);
create table #FileMap
(
	FileID bigint not null,
	UniqueID uniqueidentifier,
	NormalizedPath nvarchar(4000) collate Latin1_General_100_BIN2,
	AddedOrdinal int
);';
					declare cCompileFiles cursor local fast_forward for
						select	FileID, UniqueID, NormalizedPath, AddedOrdinal
						from #RestoreFileMap
						where DatabaseName = @TargetName
						order by AddedOrdinal, FileID;
					open cCompileFiles;
					fetch next from cCompileFiles into @MapFileID, @MapUniqueID, @MapNormalizedPath, @MapAddedOrdinal;
					while @@fetch_status = 0
					begin
						select	@BodySql += N'
insert #FileMap (FileID, UniqueID, NormalizedPath, AddedOrdinal)
	values (' + convert(nvarchar(21), @MapFileID)
							+ N', ' + iif(@MapUniqueID is null, N'null', N'''' + convert(nvarchar(36), @MapUniqueID) + N'''')
							+ N', ' + iif(@MapNormalizedPath is null, N'null', N'N''' + replace(@MapNormalizedPath, N'''', N'''''') + N'''')
							+ N', ' + iif(@MapAddedOrdinal is null, N'null', convert(nvarchar(11), @MapAddedOrdinal)) + N');';
						fetch next from cCompileFiles into @MapFileID, @MapUniqueID, @MapNormalizedPath, @MapAddedOrdinal;
					end;
					close cCompileFiles;
					deallocate cCompileFiles;
				end;

				select	@BodySql += N'
begin try';
				if @InitialDatabaseID is null
					select	@BodySql += N'
	if db_id(' + @TargetLiteral + N') is not null
		throw 50000, ''The destination changed while the restore plan was being built; run the procedure again.'', 1;';
				else
					select	@BodySql += N'
	if isnull(db_id(' + @TargetLiteral + N'), -1) <> ' + convert(nvarchar(11), @InitialDatabaseID) + N'
		or exists (
						select	1
						from sys.databases
						where database_id = ' + convert(nvarchar(11), @InitialDatabaseID) + N'
							and (state <> ' + convert(nvarchar(11), @InitialState) + N' or is_in_standby <> ' + convert(nvarchar(4), @InitialStandby) + N' or create_date <> ' + @CreateDateLiteral + N')
					)
		throw 50000, ''The destination changed while the restore plan was being built; run the procedure again.'', 1;';

				declare cCompileSteps cursor local fast_forward for
					select	Ordinal, BackupType, BackupFile, IsCopyOnly, Command
					from #RestorePlan
					where DatabaseName = @TargetName
					order by Ordinal;
				open cCompileSteps;
				fetch next from cCompileSteps into @StepOrdinal, @StepType, @StepFile, @StepIsCopyOnly, @StepCommand;
				while @@fetch_status = 0
				begin
					select	@StepFileLiteral = iif(
								@StepFile is not null,
								N'N''' + replace(@StepFile, N'''', N'''''') + N'''',
								iif(@StepType = 'FINALIZE' and @TargetRecoveryType = 'STANDBY', @StandbyLiteral, N'null')
							),
							@StepIsCopyOnlyLiteral = iif(@StepIsCopyOnly is null, N'null', convert(nvarchar(1), @StepIsCopyOnly));

					select	@BodySql += N'
	select	@StepStartTime = sysutcdatetime(),
			@StepType = ''' + replace(@StepType, N'''', N'''''') + N''',
			@StepFile = ' + @StepFileLiteral + N',
			@StepIsCopyOnly = ' + @StepIsCopyOnlyLiteral + N',
			@Sql = N''' + replace(@StepCommand, N'''', N'''''') + N''';';

					if @TargetRecoveryType = 'STANDBY' and @StepType = 'FINALIZE'
						select	@BodySql += N'
	if exists (select 1 from sys.dm_os_file_exists(' + @StandbyLiteral + N') where file_exists = 1 or file_is_a_directory = 1)
		throw 50000, ''The standby output path still exists after consuming prior undo; overwrite refused.'', 1;';

					select	@BodySql += N'
	exec z.usp_PrintString @Sql;
	exec(@Sql);';

					if @StepType in ('FULL', 'DIFF', 'LOG', 'FINALIZE')
					begin
						select	@BodySql += N'
	select	@StepEndTime = sysutcdatetime();
	insert into z.BackupRestoreHistory (BatchID, Operation, DatabaseName, SourceDatabaseName, BackupType, RecoveryType, IsCopyOnly, BackupFile, StartTime, EndTime, DurationMs, Status)
		values (' + @BatchIDLiteral + N', ''Restore'', ' + @TargetLiteral + N', ' + @SourceLiteral + N', @StepType, ' + @RecoveryLiteral + N', @StepIsCopyOnly, left(@StepFile, 1024), @StepStartTime, @StepEndTime, datediff_big(millisecond, @StepStartTime, @StepEndTime), ''Succeeded'');';

						if @HasSingleUser = 1
							select	@BodySql += N'
	if @AccessChanged = 1
		and not exists (
							select	1
							from #FileMap m
							where m.AddedOrdinal <= ' + convert(nvarchar(11), @StepOrdinal) + N'
								and not exists (
													select	1
													from sys.master_files f
													where f.database_id = ' + convert(nvarchar(11), @InitialDatabaseID) + N'
														and f.file_id = m.FileID
														and f.file_guid = m.UniqueID
														and m.NormalizedPath = ' + @PhysicalNormalizedExpr + N' collate Latin1_General_100_BIN2
												)
						)
		and not exists (
							select	1
							from sys.master_files f
							where f.database_id = ' + convert(nvarchar(11), @InitialDatabaseID) + N'
								and not exists (select 1 from #FileMap m where m.FileID = f.file_id and m.AddedOrdinal <= ' + convert(nvarchar(11), @StepOrdinal) + N')
						)
		select	@AccessCreateDate = d.create_date
		from sys.databases d
			inner join sys.database_recovery_status r on r.database_id = d.database_id
		where d.database_id = ' + convert(nvarchar(11), @InitialDatabaseID) + N'
			and d.name = ' + @TargetLiteral + N'
			and d.state = 0
			and r.family_guid = ' + @FamilyLiteral + N';
	update #RestoreExecutionState
		set AccessChanged = @AccessChanged, AccessCreateDate = @AccessCreateDate
	where StateID = 1;';
					end
					else if @StepType = 'SINGLEUSER' and @HasSingleUser = 1
						select	@BodySql += N'
	select	@AccessChanged = 1, @AccessCreateDate = ' + @CreateDateLiteral + N';
	update #RestoreExecutionState
		set AccessChanged = @AccessChanged, AccessCreateDate = @AccessCreateDate
	where StateID = 1;';
					else if @StepType = 'ACCESSMODE' and @HasSingleUser = 1
						select	@BodySql += N'
	select	@AccessChanged = AccessChanged from #RestoreExecutionState where StateID = 1;';

					fetch next from cCompileSteps into @StepOrdinal, @StepType, @StepFile, @StepIsCopyOnly, @StepCommand;
				end;
				close cCompileSteps;
				deallocate cCompileSteps;

				select	@BodySql += N'
end try
begin catch
	if @@trancount > 0
		rollback;
	select	@StepEndTime = sysutcdatetime(), @StepErrorNumber = error_number(), @StepErrorMessage = left(error_message(), 512);
	begin try
		insert into z.BackupRestoreHistory (BatchID, Operation, DatabaseName, SourceDatabaseName, BackupType, RecoveryType, IsCopyOnly, BackupFile, StartTime, EndTime, DurationMs, Status, ErrorNumber, ErrorMessage)
			values (' + @BatchIDLiteral + N', ''Restore'', ' + @TargetLiteral + N', ' + @SourceLiteral + N', @StepType, ' + @RecoveryLiteral + N', @StepIsCopyOnly, left(@StepFile, 1024), @StepStartTime, @StepEndTime, datediff_big(millisecond, @StepStartTime, @StepEndTime), ''Failed'', @StepErrorNumber, @StepErrorMessage);
	end try
	begin catch
	end catch;';

				if @HasSingleUser = 1 and @AccessModeCommand is not null
					select	@BodySql += N'
	if @AccessChanged = 1
	begin
		select	@Sql = N''' + replace(@AccessModeCommand, N'''', N'''''') + N''';
		exec z.usp_PrintString @Sql;
		begin try
			exec(@Sql);
		end try
		begin catch
			select	@Sql = N''Could not restore the destination access mode: '' + error_message();
			exec z.usp_PrintString @Sql;
		end catch;
	end;';

				if @IsParallel = 0
					select	@BodySql += N'
	throw;';

				select	@BodySql += N'
end catch;';

				if @IsParallel = 1
				begin
					select	@TaskOrdinal += 1;
					select	@TaskName = @TaskPrefix + right(N'00000' + convert(nvarchar(10), @TaskOrdinal), 5);
					select	@TaskDDL = convert(nvarchar(max), N'create procedure [z].') + quotename(@TaskName) + N'
as
begin
' + @BodySql + N'
drop procedure if exists [z].' + quotename(@TaskName) + N';
end;';
					exec(@TaskDDL);
				end
				else
				begin
					begin try
						exec(@BodySql);
					end try
					begin catch
						select	@StepEndTime = sysutcdatetime(), @ErrorNumber = error_number(), @ErrorMessage = left(error_message(), 512);
						update #Outcomes
							set Status = 'Failed', LastLSN = null, ErrorNumber = @ErrorNumber, ErrorMessage = error_message()
						where OutcomeID = @ExecutionOutcomeID;
						if not exists (select 1 from z.BackupRestoreHistory where HistoryID >= @MinHistoryID and BatchID = @RunBatchID and Operation = 'Restore' and Status = 'Failed' and DatabaseName = @TargetName)
							insert into z.BackupRestoreHistory (BatchID, Operation, DatabaseName, SourceDatabaseName, RecoveryType, StartTime, EndTime, DurationMs, Status, ErrorNumber, ErrorMessage)
								values (@RunBatchID, 'Restore', @TargetName, @ExecSourceName, @RecoveryType, @InitStartTime, @StepEndTime, datediff_big(millisecond, @InitStartTime, @StepEndTime), 'Failed', @ErrorNumber, @ErrorMessage);
						if @TargetDatabaseName is not null
							throw;
					end catch;
				end;

				fetch next from cExecuteTargets into @ExecutionOutcomeID, @TargetName, @ExecSourceName, @TargetFamily, @InitialDatabaseID, @InitialState, @InitialStandby, @InitialCreateDate, @TargetRecoveryType, @StandbyFile;
			end;
			close cExecuteTargets;
			deallocate cExecuteTargets;

			if @IsParallel = 1
				exec z.usp_WorkerPoolStart @ActionID = @ActionID, @WorkerCount = @Threads;
		end try
		begin catch
			if cursor_status('local', 'cCompileFiles') >= 0 close cCompileFiles;
			if cursor_status('local', 'cCompileFiles') > -3 deallocate cCompileFiles;
			if cursor_status('local', 'cCompileSteps') >= 0 close cCompileSteps;
			if cursor_status('local', 'cCompileSteps') > -3 deallocate cCompileSteps;
			if cursor_status('local', 'cExecuteTargets') >= 0 close cExecuteTargets;
			if cursor_status('local', 'cExecuteTargets') > -3 deallocate cExecuteTargets;
			if @IsParallel = 1
			begin
				if @@trancount > 0
					rollback;
				set context_info 0x;
				select	@StepEndTime = sysutcdatetime(), @ErrorNumber = error_number(), @ErrorMessage = left(error_message(), 512);
				begin try
					if not exists (select 1 from z.BackupRestoreHistory where HistoryID >= @MinHistoryID and BatchID = @RunBatchID and Operation = 'Restore' and Status = 'Failed')
						insert into z.BackupRestoreHistory (BatchID, Operation, RecoveryType, StartTime, EndTime, DurationMs, Status, ErrorNumber, ErrorMessage)
							values (@RunBatchID, 'Restore', @RecoveryType, @InitStartTime, @StepEndTime, datediff_big(millisecond, @InitStartTime, @StepEndTime), 'Failed', @ErrorNumber, @ErrorMessage);
				end try
				begin catch
				end catch;
				begin try
					exec z.usp_WorkerPoolCleanup @ActionID = @ActionID;
				end try
				begin catch
					if @@trancount > 0
						rollback;
				end catch;
			end;
			throw;
		end catch;

		-- Record any parallel worker targets that failed to complete all planned restore steps.
		if @IsParallel = 1
		begin
			select	@StepEndTime = sysutcdatetime();
			;with BatchHistory as
			(
				select	DatabaseName, Status
				from z.BackupRestoreHistory
				where HistoryID >= @MinHistoryID
					and BatchID = @RunBatchID
					and Operation = 'Restore'
			)
			insert into z.BackupRestoreHistory (BatchID, Operation, DatabaseName, SourceDatabaseName, RecoveryType, StartTime, EndTime, DurationMs, Status, ErrorNumber, ErrorMessage)
				select	@RunBatchID, 'Restore', t.DatabaseName, t.SourceDatabaseName, @RecoveryType,
						@InitStartTime, @StepEndTime, datediff_big(millisecond, @InitStartTime, @StepEndTime),
						'Failed', 50000, N'Restore worker task did not complete.'
				from #RestoreExecutableTargets t
				where not exists (
										select	1
										from BatchHistory h
										where h.DatabaseName collate database_default = t.DatabaseName
											and h.Status = 'Failed'
									)
					and (
						select	count(*)
						from BatchHistory h
						where h.DatabaseName collate database_default = t.DatabaseName
							and h.Status = 'Succeeded'
					) < t.ExpectedStepCount;
		end;
	end;

	-- Record any discovery or planning failures not yet captured in z.BackupRestoreHistory.
	select	@StepEndTime = sysutcdatetime();
	insert into z.BackupRestoreHistory (BatchID, Operation, DatabaseName, SourceDatabaseName, RecoveryType, BackupFile, StartTime, EndTime, DurationMs, Status, ErrorNumber, ErrorMessage)
		select	@RunBatchID, 'Restore', o.DatabaseName, o.SourceDatabaseName, @RecoveryType, left(o.BackupPath, 1024),
				@InitStartTime, @StepEndTime, datediff_big(millisecond, @InitStartTime, @StepEndTime), 'Failed', o.ErrorNumber, left(o.ErrorMessage, 512)
		from #Outcomes o
		where o.Status = 'Failed'
			and not exists (
								select	1
								from z.BackupRestoreHistory h
								where h.HistoryID >= @MinHistoryID
									and h.BatchID = @RunBatchID
									and h.Operation = 'Restore'
									and h.Status = 'Failed'
									and isnull(h.DatabaseName, N'') collate database_default = isnull(o.DatabaseName, N'') collate database_default
									and (o.DatabaseName is not null or isnull(h.BackupFile, N'') collate database_default = isnull(left(o.BackupPath, 1024), N'') collate database_default)
							);

	-- Raise if any failure was recorded in z.BackupRestoreHistory for this execution.
	;with BatchFailures as
	(
		select	coalesce(DatabaseName, SourceDatabaseName, BackupFile, N'Restore') + N': ' + left(isnull(ErrorMessage, N'Restore failed.'), 400) FailureSummary,
				row_number() over (order by HistoryID asc) RowNum
		from z.BackupRestoreHistory
		where HistoryID >= @MinHistoryID
			and BatchID = @RunBatchID
			and Operation = 'Restore'
			and Status = 'Failed'
	)
	select	@FailedCount = count(*),
			@FirstErrorMessage = max(case when RowNum = 1 then FailureSummary end)
	from BatchFailures;

	if @FailedCount > 0
	begin
		select	@ErrorMessage = iif(
					@FailedCount = 1,
					N'Restore failed for 1 entry (' + @FirstErrorMessage + N'). See z.BackupRestoreHistory (BatchID = ' + convert(nvarchar(36), @RunBatchID) + N').',
					concat(N'Restore failed for ', @FailedCount, N' entries. First failure: ', @FirstErrorMessage, N'. See z.BackupRestoreHistory (BatchID = ', convert(nvarchar(36), @RunBatchID), N').')
				);
		throw 50000, @ErrorMessage, 1;
	end;
end;
