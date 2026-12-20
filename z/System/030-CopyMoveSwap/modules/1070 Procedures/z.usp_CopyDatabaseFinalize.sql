/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/030-CopyMoveSwap/modules/1070%20Procedures/z.usp_CopyDatabaseFinalize.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/030-CopyMoveSwap/docs/copy-database.md#zusp_copydatabasefinalize

Finalizes a CopyDatabase campaign in two phases: Phase A (data finish: readiness check,
one final z.usp_SyncPublication delta pass without source table locks, drop campaign-owned
temporary v_<Table>_z_Interface views/triggers, mark configs Finalized) and Phase B
(idempotent dependency-ordered metadata deployment: table IDENTITY sync, principals,
XML schema collections, user types, sequences, synonyms, FKs, views/functions/procs/
indexed-view indexes/DML triggers, DEFAULTs and CHECKs, ownership & permissions, and
extended properties; database-level DDL triggers are excluded). Safely re-runnable.
*/
create or alter procedure z.usp_CopyDatabaseFinalize
(
	@PublicationID int = null,
	@PublicationName nvarchar(128) = null,
	@WithCheck bit = 1,
	@ContinueOnError bit = 1,
	@ShowPlan tinyint = 0,
	@PlanJson nvarchar(max) = null output
)
as
begin
	set nocount, xact_abort on;
	declare	@PlanMode tinyint = isnull(@ShowPlan, 0),
			@IsWithCheck bit = isnull(@WithCheck, 1),
			@IsContinue bit = isnull(@ContinueOnError, 1);

	if @PlanMode not in (0, 1, 2)
		throw 50000, '@ShowPlan must be 0, 1, or 2.', 1;
	if @PlanMode = 0 and (@@trancount > 0 or @@options & 2 = 2)
		throw 50000, 'z.usp_CopyDatabaseFinalize cannot be executed inside an active transaction or with implicit transactions on.', 1;

	declare	@ResolvedPubID int, @PubDescription nvarchar(max),
			@SourceDatabase sysname, @TargetDatabase sysname;

	exec z.usp_CopyDatabaseResolvePublication	@PublicationID = @PublicationID,
												@PublicationName = @PublicationName,
												@ResolvedPubID = @ResolvedPubID output,
												@PubDescription = @PubDescription output,
												@SourceDatabase = @SourceDatabase output,
												@TargetDatabase = @TargetDatabase output;

	declare	@SkipSchemaZ bit = try_convert(bit, json_value(@PubDescription, N'$.ExcludeSchemaZ')),
			@SourceExec nvarchar(300) = quotename(@SourceDatabase) + N'.sys.sp_executesql',
			@TargetExec nvarchar(300) = quotename(@TargetDatabase) + N'.sys.sp_executesql';

	create table #FinalizeConfigs(
									ConfigID int not null primary key, SourceTable nvarchar(520) not null, TargetInterface nvarchar(256) null,
									IsActive bit not null, LifecycleState nvarchar(50), IsInitCompleted bit not null,
									ErrorCount int not null, HasCurrentError bit not null, HasEndDate bit not null,
									SavedParam4 bigint, MinValidVersion bigint
								);

	insert into #FinalizeConfigs(
									ConfigID, SourceTable, TargetInterface, IsActive, LifecycleState,
									IsInitCompleted, ErrorCount, HasCurrentError, HasEndDate, SavedParam4
								)
		select	c.ConfigID,
				isnull(try_convert(nvarchar(520), c.Param1), N''),
				case
					when parsename(c.TargetObject, 2) is not null and parsename(c.TargetObject, 1) is not null and parsename(c.TargetObject, 3) is null
					then quotename(parsename(c.TargetObject, 2)) + N'.' + quotename(parsename(c.TargetObject, 1))
					else null
				end,
				c.IsActive,
				try_convert(nvarchar(50), g.Param5),
				isnull(g.IsInitializationCompleted, 0),
				isnull(g.ErrorCount, 0),
				iif(g.CurrentError is not null, 1, 0),
				iif(g.EndDate is not null, 1, 0),
				try_convert(bigint, g.Param4)
		from z.SyncConfig c
			left join z.SyncProgress g on g.ConfigID = c.ConfigID
		where c.PublicationID = @ResolvedPubID;

	declare	@HasPrepared bit = iif(exists (select 1 from #FinalizeConfigs where IsActive = 1 and LifecycleState = N'Prepared'), 1, 0);

	if @HasPrepared = 0
		and exists (select 1 from #FinalizeConfigs)
		and not exists (select 1 from #FinalizeConfigs where LifecycleState = N'Finalized')
		throw 50000, 'Cannot finalize a cancelled database copy publication.', 1;

	if @HasPrepared = 1
	begin
		if exists (select 1 from #FinalizeConfigs where IsActive = 1 and isnull(LifecycleState, N'') <> N'Prepared')
			throw 50000, 'CopyDatabase publication contains active configs that are not in Prepared state.', 1;
		if not exists (
							select	1
							from z.SyncPublication pub
								inner join z.SyncConnection sc on sc.ConnectionID = pub.SourceConnectionID
								inner join z.SyncConnection tc on tc.ConnectionID = pub.TargetConnectionID
							where pub.PublicationID = @ResolvedPubID
								and pub.IsActive = 1
								and sc.IsActive = 1
								and tc.IsActive = 1
						)
			throw 50000, 'CopyDatabase publication and its connections must be active before finalizing prepared tables.', 1;

		exec @SourceExec	N'
update f
	set MinValidVersion = change_tracking_min_valid_version(object_id(f.SourceTable, N''U''))
from #FinalizeConfigs f
where f.IsActive = 1
	and f.LifecycleState = N''Prepared'';';

		declare	@UnreadyTables nvarchar(max);
		select	@UnreadyTables = string_agg(cast(SourceTable as nvarchar(max)), N', ') within group (order by ConfigID)
		from #FinalizeConfigs
		where IsActive = 1
			and LifecycleState = N'Prepared'
			and (
					IsInitCompleted = 0
					or ErrorCount > 0
					or HasCurrentError = 1
					or HasEndDate = 0
					or SavedParam4 is null
					or MinValidVersion is null
					or SavedParam4 < MinValidVersion
				);

		if @UnreadyTables is not null
		begin
			declare	@ReadyErr nvarchar(2048) = N'One or more tables are not ready for Finalize (run z.usp_CopyDatabaseSync and resolve any errors or expired Change Tracking watermarks): ' + left(@UnreadyTables, 1800);
			throw 50000, @ReadyErr, 1;
		end;
	end;

	-- Preview mode (@ShowPlan in (1, 2)): collect Phase A + Phase B via @ShowPlan = 2 + @PlanJson (zero nested INSERT EXEC).
	if @PlanMode in (1, 2)
	begin
		create table #Plan (Ordinal int identity(1, 1) not null primary key, PartName varchar(40) not null, Definition nvarchar(max) not null);
		declare	@SubJson nvarchar(max);

		if @HasPrepared = 1
		begin
			insert into #Plan (PartName, Definition)
				values ('Final Sync', N'exec z.usp_SyncPublication @PublicationID = ' + cast(@ResolvedPubID as nvarchar(20)) + N', @RaiseError = 1;');

			insert into #Plan (PartName, Definition)
				select	'Drop Interface', N'drop view if exists ' + TargetInterface + N';'
				from #FinalizeConfigs
				where IsActive = 1 and LifecycleState = N'Prepared' and TargetInterface is not null
				order by ConfigID;

			insert into #Plan (PartName, Definition)
				select	'Finalize Config', N'update z.SyncConfig set IsActive = 0 where ConfigID = ' + cast(ConfigID as nvarchar(20)) + N'; update z.SyncProgress set Param5 = N''Finalized'' where ConfigID = ' + cast(ConfigID as nvarchar(20)) + N';'
				from #FinalizeConfigs
				where IsActive = 1 and LifecycleState = N'Prepared'
				order by ConfigID;
		end;

		exec z.usp_CopyTableIdentity @SourceDatabaseName = @SourceDatabase, @TargetDatabaseName = @TargetDatabase, @ExcludeSchemaZ = @SkipSchemaZ, @ShowPlan = 2, @PlanJson = @SubJson output;
		insert into #Plan (PartName, Definition)
			select	PartName, Definition from openjson(@SubJson) with (Ordinal int, PartName varchar(40), Definition nvarchar(max)) order by Ordinal;

		exec z.usp_CopyDatabasePrincipal @SourceDatabaseName = @SourceDatabase, @TargetDatabaseName = @TargetDatabase, @CopyRoleMembership = 1, @CopySchemaOwnership = 1, @ExcludeSchemaZ = @SkipSchemaZ, @ShowPlan = 2, @PlanJson = @SubJson output;
		insert into #Plan (PartName, Definition) select PartName, Definition from openjson(@SubJson) with (Ordinal int, PartName varchar(40), Definition nvarchar(max)) order by Ordinal;

		exec z.usp_CopyXmlSchemaCollection @SourceDatabaseName = @SourceDatabase, @TargetDatabaseName = @TargetDatabase, @ExcludeSchemaZ = @SkipSchemaZ, @ShowPlan = 2, @PlanJson = @SubJson output;
		insert into #Plan (PartName, Definition) select PartName, Definition from openjson(@SubJson) with (Ordinal int, PartName varchar(40), Definition nvarchar(max)) order by Ordinal;

		exec z.usp_CopyUserType @SourceDatabaseName = @SourceDatabase, @TargetDatabaseName = @TargetDatabase, @IncludeAliasTypes = 1, @IncludeTableTypes = 1, @ExcludeSchemaZ = @SkipSchemaZ, @ShowPlan = 2, @PlanJson = @SubJson output;
		insert into #Plan (PartName, Definition) select PartName, Definition from openjson(@SubJson) with (Ordinal int, PartName varchar(40), Definition nvarchar(max)) order by Ordinal;

		exec z.usp_CopySequence @SourceDatabaseName = @SourceDatabase, @TargetDatabaseName = @TargetDatabase, @SyncCurrentValue = 1, @ExcludeSchemaZ = @SkipSchemaZ, @ShowPlan = 2, @PlanJson = @SubJson output;
		insert into #Plan (PartName, Definition) select PartName, Definition from openjson(@SubJson) with (Ordinal int, PartName varchar(40), Definition nvarchar(max)) order by Ordinal;

		exec z.usp_CopySynonym @SourceDatabaseName = @SourceDatabase, @TargetDatabaseName = @TargetDatabase, @ExcludeSchemaZ = @SkipSchemaZ, @ShowPlan = 2, @PlanJson = @SubJson output;
		insert into #Plan (PartName, Definition) select PartName, Definition from openjson(@SubJson) with (Ordinal int, PartName varchar(40), Definition nvarchar(max)) order by Ordinal;

		exec z.usp_CopyForeignKey @SourceDatabaseName = @SourceDatabase, @TargetDatabaseName = @TargetDatabase, @WithCheck = @IsWithCheck, @ExcludeSchemaZ = @SkipSchemaZ, @ShowPlan = 2, @PlanJson = @SubJson output;
		insert into #Plan (PartName, Definition) select PartName, Definition from openjson(@SubJson) with (Ordinal int, PartName varchar(40), Definition nvarchar(max)) order by Ordinal;

		exec z.usp_CopySqlModule @SourceDatabaseName = @SourceDatabase, @TargetDatabaseName = @TargetDatabase, @ObjectTypes = N'V,FN,IF,TF,P,TR', @MapFileGroups = 1, @ExcludeSchemaZ = @SkipSchemaZ, @ShowPlan = 2, @PlanJson = @SubJson output;
		insert into #Plan (PartName, Definition) select PartName, Definition from openjson(@SubJson) with (Ordinal int, PartName varchar(40), Definition nvarchar(max)) order by Ordinal;

		exec z.usp_CopyDefaultConstraint @SourceDatabaseName = @SourceDatabase, @TargetDatabaseName = @TargetDatabase, @ExcludeSchemaZ = @SkipSchemaZ, @ShowPlan = 2, @PlanJson = @SubJson output;
		insert into #Plan (PartName, Definition) select PartName, Definition from openjson(@SubJson) with (Ordinal int, PartName varchar(40), Definition nvarchar(max)) order by Ordinal;

		exec z.usp_CopyCheckConstraint @SourceDatabaseName = @SourceDatabase, @TargetDatabaseName = @TargetDatabase, @WithCheck = @IsWithCheck, @ExcludeSchemaZ = @SkipSchemaZ, @ShowPlan = 2, @PlanJson = @SubJson output;
		insert into #Plan (PartName, Definition) select PartName, Definition from openjson(@SubJson) with (Ordinal int, PartName varchar(40), Definition nvarchar(max)) order by Ordinal;

		exec z.usp_CopyUserPermission @DatabaseName = @SourceDatabase, @TargetDatabaseName = @TargetDatabase, @SourceUser = null, @CopyRoleMembership = 0, @CopyOwnership = 1, @ExcludeServiceBroker = 1, @ExcludeSchemaZ = @SkipSchemaZ, @ShowPlan = 2, @PlanJson = @SubJson output;
		insert into #Plan (PartName, Definition) select PartName, Definition from openjson(@SubJson) with (Ordinal int, PartName varchar(40), Definition nvarchar(max)) order by Ordinal;

		exec z.usp_CopyExtendedProperty @SourceDatabaseName = @SourceDatabase, @TargetDatabaseName = @TargetDatabase, @ExcludeServiceBroker = 1, @ExcludeDatabaseDdlTriggers = 1, @ExcludeSchemaZ = @SkipSchemaZ, @ShowPlan = 2, @PlanJson = @SubJson output;
		insert into #Plan (PartName, Definition) select PartName, Definition from openjson(@SubJson) with (Ordinal int, PartName varchar(40), Definition nvarchar(max)) order by Ordinal;

		select	@PlanJson = isnull((
										select	Ordinal, PartName, Definition
										from #Plan
										order by Ordinal
										for json path
									), N'[]');
		if @PlanMode = 1
			select	Ordinal, PartName, Definition
			from #Plan
			order by Ordinal;
		return;
	end;

	-- =========================================================================
	-- Phase A: Data Finish (skipped on re-run once already finalized)
	-- =========================================================================
	if @HasPrepared = 1
	begin
		declare	@PubSemaphoreName nvarchar(200) = N'z.SyncPublication:' + cast(@ResolvedPubID as nvarchar(20)),
				@PubLockSlot int = 0;
		exec @PubLockSlot = z.usp_AcquireSemaphore @SemaphoreName = @PubSemaphoreName, @TotalCount = 1, @LockOwner = 'Session', @LockTimeout = 0;
		if @PubLockSlot < 1
			throw 50000, 'Cannot finalize CopyDatabase publication while synchronization is already running.', 1;

		begin try
			exec z.usp_SyncPublication	@PublicationID = @ResolvedPubID,
										@RaiseError = 1;
			select	@PubLockSlot = 0;
		end try
		begin catch
			if @PubLockSlot > 0
				exec z.usp_ReleaseSemaphore @SemaphoreName = @PubSemaphoreName, @SuppressException = 1, @Slot = @PubLockSlot, @LockOwner = 'Session';
			throw;
		end catch;

		declare	@CfgID int, @TargetInterface nvarchar(256), @DropSql nvarchar(max);
		declare cFinalSync cursor local static forward_only read_only for
			select	ConfigID, TargetInterface
			from #FinalizeConfigs
			where IsActive = 1 and LifecycleState = N'Prepared'
			order by ConfigID;
		open cFinalSync;
		fetch next from cFinalSync into @CfgID, @TargetInterface;
		while @@fetch_status = 0
		begin
			if @TargetInterface is not null
			begin
				select	@DropSql = N'
if object_id(@TargetInterface, N''V'') is not null
	and exists (
					select	1
					from sys.triggers tr
					where tr.parent_id = object_id(@TargetInterface, N''V'')
						and tr.is_instead_of_trigger = 1
						and tr.name = N''TRI_'' + object_name(object_id(@TargetInterface, N''V''))
				)
begin
	declare	@Sql nvarchar(max) = N''drop view '' + @TargetInterface + N'';'';
	exec(@Sql);
end;';
				exec @TargetExec @DropSql, N'@TargetInterface nvarchar(256)', @TargetInterface = @TargetInterface;
			end;

			update z.SyncConfig set IsActive = 0 where ConfigID = @CfgID;
			update z.SyncProgress set Param5 = N'Finalized' where ConfigID = @CfgID;

			fetch next from cFinalSync into @CfgID, @TargetInterface;
		end;
		close cFinalSync;
		deallocate cFinalSync;

		update z.SyncPublication set IsActive = 0 where PublicationID = @ResolvedPubID;
	end
	else
		update z.SyncPublication set IsActive = 0 where PublicationID = @ResolvedPubID and IsActive <> 0;

	-- =========================================================================
	-- Phase B: Metadata Finish (idempotent, strict dependency order)
	-- =========================================================================
	-- 1. Advance-only table IDENTITY sync (idempotent across re-runs).
	exec z.usp_CopyTableIdentity
		@SourceDatabaseName = @SourceDatabase,
		@TargetDatabaseName = @TargetDatabase,
		@ExcludeSchemaZ = @SkipSchemaZ,
		@ContinueOnError = @IsContinue;

	-- 2. Database principals, role memberships, and explicit schema/role ownership.
	exec z.usp_CopyDatabasePrincipal
		@SourceDatabaseName = @SourceDatabase,
		@TargetDatabaseName = @TargetDatabase,
		@CopyRoleMembership = 1,
		@CopySchemaOwnership = 1,
		@ExcludeSchemaZ = @SkipSchemaZ,
		@ContinueOnError = @IsContinue;

	-- 3. XML schema collections, user-defined types (alias + table types), sequences (exact value), synonyms.
	exec z.usp_CopyXmlSchemaCollection
		@SourceDatabaseName = @SourceDatabase,
		@TargetDatabaseName = @TargetDatabase,
		@ExcludeSchemaZ = @SkipSchemaZ,
		@ContinueOnError = @IsContinue;

	exec z.usp_CopyUserType
		@SourceDatabaseName = @SourceDatabase,
		@TargetDatabaseName = @TargetDatabase,
		@IncludeAliasTypes = 1,
		@IncludeTableTypes = 1,
		@ExcludeSchemaZ = @SkipSchemaZ,
		@ContinueOnError = @IsContinue;

	exec z.usp_CopySequence
		@SourceDatabaseName = @SourceDatabase,
		@TargetDatabaseName = @TargetDatabase,
		@SyncCurrentValue = 1,
		@ExcludeSchemaZ = @SkipSchemaZ,
		@ContinueOnError = @IsContinue;

	exec z.usp_CopySynonym
		@SourceDatabaseName = @SourceDatabase,
		@TargetDatabaseName = @TargetDatabase,
		@ExcludeSchemaZ = @SkipSchemaZ,
		@ContinueOnError = @IsContinue;

	-- 4. FOREIGN KEY constraints.
	exec z.usp_CopyForeignKey
		@SourceDatabaseName = @SourceDatabase,
		@TargetDatabaseName = @TargetDatabase,
		@WithCheck = @IsWithCheck,
		@ExcludeSchemaZ = @SkipSchemaZ,
		@ContinueOnError = @IsContinue;

	-- 5. Dependency-ordered views, functions, procedures, indexed views (delegated to z.usp_CopyIndexedView
	--    at their topological position so WITH (NOEXPAND) callers compile), and DML triggers.
	--    Database-level DDL triggers are excluded from CopyDatabase.
	exec z.usp_CopySqlModule
		@SourceDatabaseName = @SourceDatabase,
		@TargetDatabaseName = @TargetDatabase,
		@ObjectTypes = N'V,FN,IF,TF,P,TR',
		@MapFileGroups = 1,
		@ExcludeSchemaZ = @SkipSchemaZ,
		@ContinueOnError = @IsContinue;

	-- 6. DEFAULT and CHECK constraints (after sequences and SQL modules so sequence/UDF-backed constraints succeed on first pass).
	exec z.usp_CopyDefaultConstraint
		@SourceDatabaseName = @SourceDatabase,
		@TargetDatabaseName = @TargetDatabase,
		@ExcludeSchemaZ = @SkipSchemaZ,
		@ContinueOnError = @IsContinue;

	exec z.usp_CopyCheckConstraint
		@SourceDatabaseName = @SourceDatabase,
		@TargetDatabaseName = @TargetDatabase,
		@WithCheck = @IsWithCheck,
		@ExcludeSchemaZ = @SkipSchemaZ,
		@ContinueOnError = @IsContinue;

	-- 7. Explicit ownership and non-Service-Broker permissions across all securable classes.
	exec z.usp_CopyUserPermission
		@DatabaseName = @SourceDatabase,
		@TargetDatabaseName = @TargetDatabase,
		@SourceUser = null,
		@CopyRoleMembership = 0,
		@CopyOwnership = 1,
		@ExcludeServiceBroker = 1,
		@ExcludeSchemaZ = @SkipSchemaZ,
		@ContinueOnError = @IsContinue;

	-- 8. Extended properties (excluding Service Broker and database-level DDL triggers).
	exec z.usp_CopyExtendedProperty
		@SourceDatabaseName = @SourceDatabase,
		@TargetDatabaseName = @TargetDatabase,
		@ExcludeServiceBroker = 1,
		@ExcludeDatabaseDdlTriggers = 1,
		@ExcludeSchemaZ = @SkipSchemaZ,
		@ContinueOnError = @IsContinue;
end
go
