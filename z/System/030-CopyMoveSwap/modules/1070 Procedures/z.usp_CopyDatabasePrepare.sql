/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/030-CopyMoveSwap/modules/1070%20Procedures/z.usp_CopyDatabasePrepare.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/030-CopyMoveSwap/docs/copy-database.md#zusp_copydatabaseprepare

Prepares a same-instance database copy campaign under a single SyncPublication: validates
required target filegroups upfront, deploys prerequisite schemas, XML schema collections,
alias types, all non-SchemaZ partition functions and ROWS partition schemes, and computed-column
scalar UDFs, creates missing tables with upfront indexes (deferring DEFAULT constraints and
sequences to Finalize and preserving pre-existing target tables as-is), validates upfront that
no source or target objects collide with planned v_<Table>_z_Interface / TRI_v_<Table>_z_Interface
names, enables table-level Change Tracking, deploys temporary v_<Table>_z_Interface views/triggers,
and registers 020-Sync ChangeTracking configs in descending RowCount order.
*/
create or alter procedure z.usp_CopyDatabasePrepare
(
	@SourceDatabaseName nvarchar(max),
	@TargetDatabaseName nvarchar(max),
	@PublicationName nvarchar(128) = null,
	@PublicationID int = null output,
	@DataCompression varchar(20) = null,
	@BatchSize int = 1500,
	@InitDeltaIntervalInSecond int = 0,
	@SourceTransactionIsolationLevel varchar(32) = 'read committed',
	@ExcludeSchemaZ bit = null,
	@ShowPlan tinyint = 0,
	@PlanJson nvarchar(max) = null output
)
as
begin
	set nocount, xact_abort on;
	declare	@PlanMode tinyint = isnull(@ShowPlan, 0),
			@NormalizedCompression varchar(20) = upper(nullif(trim(@DataCompression), '')),
			@NormalizedIsolation varchar(32) = lower(nullif(trim(@SourceTransactionIsolationLevel), '')),
			@EffectiveBatchSize int = isnull(@BatchSize, 1500),
			@EffectiveInitDeltaInterval int = isnull(@InitDeltaIntervalInSecond, 0),
			@FilterID int;

	if @PlanMode not in (0, 1, 2)
		throw 50000, '@ShowPlan must be 0, 1, or 2.', 1;
	if @NormalizedCompression is not null and @NormalizedCompression not in ('NONE', 'ROW', 'PAGE', 'COLUMNSTORE', 'COLUMNSTORE_ARCHIVE')
		throw 50000, 'Unsupported @DataCompression value.', 1;
	if @NormalizedIsolation is null
		or @NormalizedIsolation = 'read uncommitted'
		or @NormalizedIsolation not in ('read committed', 'repeatable read', 'snapshot', 'serializable')
		throw 50000, '@SourceTransactionIsolationLevel must be read committed, repeatable read, snapshot, or serializable.', 1;
	if @EffectiveBatchSize < 0
		throw 50000, '@BatchSize must be 0 or positive.', 1;
	if @EffectiveInitDeltaInterval < 0
		throw 50000, '@InitDeltaIntervalInSecond must be non-negative.', 1;
	if @PublicationName is not null
		and (datalength(@PublicationName) <> datalength(trim(@PublicationName)) or @PublicationName = N'')
		throw 50000, '@PublicationName must not be empty or have leading or trailing whitespace.', 1;

	select	@FilterID = FilterID
	from z.SyncFilter
	where Name = N'ChangeTracking';
	if @FilterID is null
		throw 50000, 'Run the Sync filter data initializer before preparing a database copy.', 1;

	declare	@SourceDatabase sysname = z.fn_ResolveDatabaseName(@SourceDatabaseName),
			@TargetDatabase sysname = z.fn_ResolveDatabaseName(@TargetDatabaseName);
	if @SourceDatabase is null
		throw 50000, '@SourceDatabaseName must identify an existing online accessible database.', 1;
	if @TargetDatabase is null
		throw 50000, '@TargetDatabaseName must identify an existing online accessible database.', 1;
	if db_id(@SourceDatabase) = db_id(@TargetDatabase)
		throw 50000, '@SourceDatabaseName and @TargetDatabaseName must be different databases.', 1;

	declare	@SourceExec nvarchar(300) = quotename(@SourceDatabase) + N'.sys.sp_executesql',
			@TargetExec nvarchar(300) = quotename(@TargetDatabase) + N'.sys.sp_executesql',
			@HasSchemaZ bit = 0,
			@DbCTEnabled bit = iif(exists (select 1 from sys.change_tracking_databases where database_id = db_id(@SourceDatabase)), 1, 0);

	if @PlanMode = 0 and @DbCTEnabled = 0
		throw 50000, 'Database-level Change Tracking must be enabled on @SourceDatabaseName before preparing a database copy.', 1;

	if @ExcludeSchemaZ is null
	begin
		if db_id(@SourceDatabase) = db_id()
			select	@HasSchemaZ = 1;
		else
			exec @SourceExec	N'select @HasSchemaZ = iif(object_id(N''z.Systems'', N''U'') is not null, 1, 0);',
								N'@HasSchemaZ bit output',
								@HasSchemaZ = @HasSchemaZ output;
	end;
	declare	@SkipSchemaZ bit = isnull(@ExcludeSchemaZ, @HasSchemaZ),
			@SkipCdc bit = iif(exists (select 1 from sys.databases where database_id = db_id(@SourceDatabase) and is_cdc_enabled = 1), 1, 0);

	-- Look up existing publication if caller supplied @PublicationID or @PublicationName.
	declare	@LookupPubID int = null;
	if @PublicationID is not null
		select	@LookupPubID = PublicationID from z.SyncPublication where PublicationID = @PublicationID;
	else if @PublicationName is not null
		select	@LookupPubID = PublicationID from z.SyncPublication where Name = @PublicationName;

	create table #CopyTables(
								ObjectID int not null primary key, SchemaName nvarchar(128) not null, TableName nvarchar(128) not null,
								QuotedName nvarchar(520) not null, ExistsInTarget bit not null default (0),
								HasPK bit not null default (0), HasTimestampPK bit not null default (0), IsSyncIncompatible bit not null default (0),
								HasUnsupportedTableFeature bit not null default (0), HasUnsupportedColumn bit not null default (0), HasUnsupportedIndex bit not null default (0),
								Action varchar(30) not null default ('CopyTable'), [RowCount] bigint not null default (0), Reason varchar(60)
							);
	create table #NeededFGs (FGName nvarchar(128) collate Latin1_General_100_BIN2 not null primary key, TargetFGName nvarchar(128) null, IsReadOnly bit null);
	create table #NeededUdfs (ObjectID int not null primary key, SchemaName nvarchar(128) not null, UdfName nvarchar(128) not null, DepLevel int null);
	create table #NeededUdfDeps (ReferencingID int not null, ReferencedID int not null, primary key (ReferencingID, ReferencedID));

	declare	@SourceDefaultFG nvarchar(128);
	declare	@DiscoverTablesSQL nvarchar(max) = N'
select	@SourceDefaultFG = name from sys.filegroups where is_default = 1 and type = ''FG'';

insert into #CopyTables(
							ObjectID, SchemaName, TableName, QuotedName, HasPK, HasTimestampPK,
							IsSyncIncompatible, HasUnsupportedTableFeature, HasUnsupportedColumn, HasUnsupportedIndex, [RowCount]
						)
	select	t.object_id,
			s.name,
			t.name,
			quotename(s.name) + N''.'' + quotename(t.name),
			iif(exists (select 1 from sys.indexes pk where pk.object_id = t.object_id and pk.is_primary_key = 1), 1, 0),
			iif(exists (
							select	1
							from sys.indexes pk
								inner join sys.index_columns pkc on pkc.object_id = pk.object_id and pkc.index_id = pk.index_id and pkc.key_ordinal > 0
								inner join sys.columns c on c.object_id = pkc.object_id and c.column_id = pkc.column_id
							where pk.object_id = t.object_id
								and pk.is_primary_key = 1
								and c.system_type_id = 189
						), 1, 0),
			iif(
					len(t.name) > 110
					or len(quotename(s.name) + N''.'' + quotename(N''v_'' + t.name + N''_z_Interface'')) > 256
					or exists (select 1 from sys.columns c where c.object_id = t.object_id and c.name = N''__$IsDeleted''),
					1, 0
				),
			iif(
					t.is_memory_optimized = 1 or t.temporal_type <> 0 or t.is_filetable = 1
					or t.is_node = 1 or t.is_edge = 1 or t.filestream_data_space_id <> 0
					or exists (select 1 from sys.fulltext_indexes ft where ft.object_id = t.object_id),
					1, 0
				),
			iif(
					exists (
								select	1
								from sys.columns c
								where c.object_id = t.object_id
									and (
											c.is_sparse = 1 or c.is_column_set = 1 or c.generated_always_type <> 0
											or c.is_hidden = 1 or c.encryption_type is not null or c.is_filestream = 1 or c.rule_object_id <> 0
											or (c.system_type_id in (165, 167, 173, 175) and c.is_ansi_padded = 0)
											or (c.default_object_id <> 0 and not exists (select 1 from sys.default_constraints d where d.object_id = c.default_object_id))
										)
							)
					or exists (select 1 from sys.masked_columns mc where mc.object_id = t.object_id and mc.is_masked = 1),
					1, 0
				),
			iif(
					exists (select 1 from sys.indexes ix where ix.object_id = t.object_id and (ix.type not in (0, 1, 2, 3, 5, 6) or ix.is_disabled = 1 or ix.is_hypothetical = 1))
					or exists (select 1 from sys.xml_indexes xi where xi.object_id = t.object_id and xi.xml_index_type_description not in (''PRIMARY_XML'', ''SECONDARY_XML''))
					or (@NormalizedCompression is not null and @NormalizedCompression <> ''NONE'' and exists (select 1 from sys.xml_indexes xi where xi.object_id = t.object_id))
					or (@NormalizedCompression in (''NONE'', ''ROW'', ''PAGE'') and exists (select 1 from sys.indexes ix where ix.object_id = t.object_id and ix.type in (5, 6)))
					or (@NormalizedCompression in (''COLUMNSTORE'', ''COLUMNSTORE_ARCHIVE'') and exists (select 1 from sys.indexes ix where ix.object_id = t.object_id and ix.type in (0, 1, 2))),
					1, 0
				),
			isnull(sz.RowCnt, 0)
	from sys.tables t
		inner join sys.schemas s on s.schema_id = t.schema_id
		left join (
					select	object_id, sum(rows) RowCnt
					from sys.partitions
					where index_id in (0, 1)
					group by object_id
				  ) sz on sz.object_id = t.object_id
	where t.is_ms_shipped = 0
		and s.name not in (N''sys'', N''INFORMATION_SCHEMA'')
		and (@SkipSchemaZ = 0 or s.name <> N''z'')
		and (@SkipCdc = 0 or s.name <> N''cdc'');';

	exec @SourceExec	@DiscoverTablesSQL,
						N'@SkipSchemaZ bit, @SkipCdc bit, @NormalizedCompression varchar(20), @SourceDefaultFG nvarchar(128) output',
						@SkipSchemaZ = @SkipSchemaZ,
						@SkipCdc = @SkipCdc,
						@NormalizedCompression = @NormalizedCompression,
						@SourceDefaultFG = @SourceDefaultFG output;

	-- Match pre-existing target tables using target database collation (CI on CI target, CS on CS target).
	exec @TargetExec	N'
update ct
	set ExistsInTarget = 1
from #CopyTables ct
where exists (
				select	1
				from sys.tables t
					inner join sys.schemas s on s.schema_id = t.schema_id
				where t.is_ms_shipped = 0
					and s.name = ct.SchemaName collate database_default
					and t.name = ct.TableName collate database_default
			);';

	update #CopyTables
		set Action = case
						when HasPK = 0 or HasTimestampPK = 1 or IsSyncIncompatible = 1 then 'Unsupported'
						when ExistsInTarget = 1 then 'SyncPreExistingTable'
						when HasUnsupportedTableFeature = 1 or HasUnsupportedColumn = 1 or HasUnsupportedIndex = 1 then 'Unsupported'
						else 'CopyTable'
					 end,
			Reason = case
						when HasPK = 0 then 'NoPrimaryKey'
						when HasTimestampPK = 1 then 'TimestampPrimaryKey'
						when IsSyncIncompatible = 1 then 'SyncIncompatibleTable'
						when ExistsInTarget = 1 then null
						when HasUnsupportedTableFeature = 1 then 'UnsupportedTableFeature'
						when HasUnsupportedColumn = 1 then 'UnsupportedColumn'
						when HasUnsupportedIndex = 1 then 'UnsupportedIndex'
					 end;

	declare	@DiscoverDepsSQL nvarchar(max) = N'
-- Optional SQL Server 2022/2025 catalog checks guarded by col_length for 2019 baseline compatibility.
if col_length(N''sys.partitions'', N''xml_compression'') is not null
	exec(N''
update o
	set Action = ''''Unsupported'''',
		Reason = ''''UnsupportedIndex''''
from #CopyTables o
where o.Action = ''''CopyTable''''
	and (
			exists (select 1 from sys.partitions p where p.object_id = o.ObjectID and p.xml_compression = 1)
			or exists (
							select	1
							from sys.internal_tables it
								inner join sys.partitions p on p.object_id = it.object_id
							where it.parent_id = o.ObjectID
								and p.xml_compression = 1
						)
		);'');

if col_length(N''sys.index_columns'', N''column_store_order_ordinal'') is not null
	exec(N''
update o
	set Action = ''''Unsupported'''',
		Reason = ''''UnsupportedIndex''''
from #CopyTables o
where o.Action = ''''CopyTable''''
	and exists (select 1 from sys.index_columns ic where ic.object_id = o.ObjectID and ic.column_store_order_ordinal > 0);'');

if col_length(N''sys.index_columns'', N''data_clustering_ordinal'') is not null
	exec(N''
update o
	set Action = ''''Unsupported'''',
		Reason = ''''UnsupportedIndex''''
from #CopyTables o
where o.Action = ''''CopyTable''''
	and exists (select 1 from sys.index_columns ic where ic.object_id = o.ObjectID and ic.data_clustering_ordinal > 0);'');

-- Non-default ROWS filegroups required by CopyTable tables, all non-SchemaZ ROWS partition schemes, and non-partitioned indexed views.
;with RawFGs as
(
	-- Non-partitioned CopyTable indexes (heap, clustered, NC, columnstore)
	select	fg.name collate Latin1_General_100_BIN2 FGName
	from #CopyTables ct
		inner join sys.indexes i on i.object_id = ct.ObjectID
		inner join sys.filegroups fg on fg.data_space_id = i.data_space_id
	where ct.Action = ''CopyTable''
		and fg.type = ''FG''
		and fg.is_default = 0
	union
	-- CopyTable LOB filegroups (non-partitioned base)
	select	fg.name collate Latin1_General_100_BIN2
	from #CopyTables ct
		inner join sys.tables t on t.object_id = ct.ObjectID
		inner join sys.indexes bi on bi.object_id = t.object_id and bi.index_id in (0, 1)
		inner join sys.filegroups fg on fg.data_space_id = t.lob_data_space_id
	where ct.Action = ''CopyTable''
		and t.lob_data_space_id <> 0
		and not exists (select 1 from sys.partition_schemes ps where ps.data_space_id = bi.data_space_id)
		and fg.type = ''FG''
		and fg.is_default = 0
	union
	-- All non-SchemaZ ROWS partition scheme destinations (1..fanout + NEXT USED, matching z.usp_CopyPartitionScheme)
	select	fg.name collate Latin1_General_100_BIN2
	from sys.partition_schemes ps
		inner join sys.destination_data_spaces d on d.partition_scheme_id = ps.data_space_id
		inner join sys.filegroups fg on fg.data_space_id = d.data_space_id
	where fg.type = ''FG''
		and fg.is_default = 0
		and not exists (
							select	1
							from sys.destination_data_spaces d2
								inner join sys.filegroups fg2 on fg2.data_space_id = d2.data_space_id
							where d2.partition_scheme_id = ps.data_space_id
								and fg2.type <> ''FG''
						)
		and not (
					@SkipSchemaZ = 1
					and ps.name like N''PS[_]SchemaZ%''
					and not exists (
										select	1
										from sys.indexes i
											inner join sys.objects o on o.object_id = i.object_id
										where i.data_space_id = ps.data_space_id
											and o.is_ms_shipped = 0
											and schema_name(o.schema_id) not in (N''z'', N''sys'', N''INFORMATION_SCHEMA'')
									)
				)
	union
	-- Non-partitioned indexed views
	select	fg.name collate Latin1_General_100_BIN2
	from sys.views v
		inner join sys.indexes i on i.object_id = v.object_id and i.index_id > 0 and i.type in (1, 2) and i.is_hypothetical = 0
		inner join sys.filegroups fg on fg.data_space_id = i.data_space_id
	where v.is_ms_shipped = 0
		and schema_name(v.schema_id) not in (N''sys'', N''INFORMATION_SCHEMA'')
		and (@SkipSchemaZ = 0 or schema_name(v.schema_id) <> N''z'')
		and (@SkipCdc = 0 or schema_name(v.schema_id) <> N''cdc'')
		and fg.type = ''FG''
		and fg.is_default = 0
)
insert into #NeededFGs (FGName)
	select distinct FGName from RawFGs;

-- Detect scalar UDFs referenced by CopyTable computed columns (DEFAULT and CHECK constraints are deferred to Finalize).
;with UdfClosure as
(
	select distinct
			o.object_id ObjectID,
			cast(N'','' + cast(o.object_id as nvarchar(20)) + N'','' as nvarchar(max)) Visited
	from #CopyTables ct
		inner join sys.sql_expression_dependencies d on d.referencing_id = ct.ObjectID
		inner join sys.objects o on o.object_id = d.referenced_id
	where ct.Action = ''CopyTable''
		and o.type = ''FN''
		and o.is_ms_shipped = 0
	union all
	select	o.object_id,
			u.Visited + cast(o.object_id as nvarchar(20)) + N'',''
	from UdfClosure u
		inner join sys.sql_expression_dependencies d on d.referencing_id = u.ObjectID
		inner join sys.objects o on o.object_id = d.referenced_id
	where o.type = ''FN''
		and o.is_ms_shipped = 0
		and charindex(N'','' + cast(o.object_id as nvarchar(20)) + N'','', u.Visited) = 0
)
insert into #NeededUdfs (ObjectID, SchemaName, UdfName)
	select distinct o.object_id, s.name, o.name
	from UdfClosure u
		inner join sys.objects o on o.object_id = u.ObjectID
		inner join sys.schemas s on s.schema_id = o.schema_id
	where (@SkipSchemaZ = 0 or s.name <> N''z'')
		and (@SkipCdc = 0 or s.name <> N''cdc'');

insert into #NeededUdfDeps (ReferencingID, ReferencedID)
	select distinct d.referencing_id, d.referenced_id
	from sys.sql_expression_dependencies d
		inner join #NeededUdfs a on a.ObjectID = d.referencing_id
		inner join #NeededUdfs b on b.ObjectID = d.referenced_id
	where d.referencing_id <> d.referenced_id;';

	exec @SourceExec	@DiscoverDepsSQL,
						N'@SkipSchemaZ bit, @SkipCdc bit',
						@SkipSchemaZ = @SkipSchemaZ,
						@SkipCdc = @SkipCdc;

	-- Validate required non-default target filegroups upfront using target DB collation before creating any objects.
	if exists (select 1 from #NeededFGs)
		exec @TargetExec	N'
update n
	set TargetFGName = fg.name,
		IsReadOnly = fg.is_read_only
from #NeededFGs n
	inner join sys.filegroups fg on fg.type = ''FG'' and fg.name = n.FGName collate database_default;';

	declare	@InvalidFGs nvarchar(max);
	select	@InvalidFGs = string_agg(cast(quotename(FGName) + iif(TargetFGName is null, N' (missing)', N' (read-only)') as nvarchar(max)), N', ') within group (order by FGName)
	from #NeededFGs
	where TargetFGName is null or IsReadOnly = 1;

	if @InvalidFGs is not null
	begin
		declare	@FgErr nvarchar(2048) = N'Target database is missing or has read-only required filegroup(s): ' + @InvalidFGs + N'.';
		throw 50000, @FgErr, 1;
	end;

	-- Mark tables already registered as active 'Prepared' configs in the target publication for idempotent re-runs.
	if @LookupPubID is not null
		update ct
			set Action = 'AlreadyPrepared',
				Reason = null
		from #CopyTables ct
			inner join z.SyncConfig c on c.PublicationID = @LookupPubID
				and c.IsActive = 1
				and try_convert(nvarchar(520), c.Param1) collate Latin1_General_100_BIN2 = ct.QuotedName collate Latin1_General_100_BIN2
				and c.TargetObject collate Latin1_General_100_BIN2 = (quotename(ct.SchemaName) + N'.' + quotename(N'v_' + ct.TableName + N'_z_Interface')) collate Latin1_General_100_BIN2
			inner join z.SyncProgress g on g.ConfigID = c.ConfigID
				and try_convert(nvarchar(50), g.Param5) = N'Prepared'
		where ct.Action in ('CopyTable', 'SyncPreExistingTable');

	-- Validate upfront that planned v_<Table>_z_Interface views and TRI_v_<Table>_z_Interface triggers
	-- do not collide with existing objects in either source or target before making any mutations.
	create table #PlannedInterfaces(
										SchemaName nvarchar(128) not null, TableName nvarchar(128) not null, Action varchar(30) not null,
										QuotedInterface nvarchar(520) not null, QuotedTrigger nvarchar(520) not null,
										SourceCollision bit not null default (0), TargetCollision bit not null default (0)
									);
	insert into #PlannedInterfaces (SchemaName, TableName, Action, QuotedInterface, QuotedTrigger)
		select	SchemaName,
				TableName,
				Action,
				quotename(SchemaName) + N'.' + quotename(N'v_' + TableName + N'_z_Interface'),
				quotename(SchemaName) + N'.' + quotename(N'TRI_v_' + TableName + N'_z_Interface')
		from #CopyTables
		where Action in ('CopyTable', 'SyncPreExistingTable', 'AlreadyPrepared');

	if exists (select 1 from #PlannedInterfaces)
	begin
		exec @SourceExec	N'
update p
	set SourceCollision = 1
from #PlannedInterfaces p
where object_id(p.QuotedInterface) is not null
	or object_id(p.QuotedTrigger) is not null;';

		exec @TargetExec	N'
update p
	set TargetCollision = 1
from #PlannedInterfaces p
where (
			p.Action <> ''AlreadyPrepared''
			and (object_id(p.QuotedInterface) is not null or object_id(p.QuotedTrigger) is not null)
		)
	or (
			p.Action = ''AlreadyPrepared''
			and (
					(object_id(p.QuotedInterface) is not null and object_id(p.QuotedInterface, N''V'') is null)
					or (
							object_id(p.QuotedInterface, N''V'') is not null
							and not exists (
												select	1
												from sys.triggers tr
												where tr.parent_id = object_id(p.QuotedInterface, N''V'')
													and tr.is_instead_of_trigger = 1
													and tr.object_id = object_id(p.QuotedTrigger, N''TR'')
											)
						)
					or (
							object_id(p.QuotedTrigger) is not null
							and not exists (
												select	1
												from sys.triggers tr
												where tr.object_id = object_id(p.QuotedTrigger, N''TR'')
													and tr.parent_id = object_id(p.QuotedInterface, N''V'')
											)
						)
				)
		);';

		declare	@InterfaceCollisions nvarchar(max);
		select	@InterfaceCollisions = string_agg(
													cast(
															QuotedInterface
															+ case
																when SourceCollision = 1 and TargetCollision = 1 then N' (source & target)'
																when SourceCollision = 1 then N' (source)'
																else N' (target)'
															  end as nvarchar(max)
														),
													N', '
												) within group (order by SchemaName, TableName)
		from #PlannedInterfaces
		where SourceCollision = 1
			or TargetCollision = 1;

		if @InterfaceCollisions is not null
		begin
			declare	@CollisionErr nvarchar(2048) = N'Interface name collision detected before Prepare (existing object matches planned v_<Table>_z_Interface or TRI_v_<Table>_z_Interface): ' + left(@InterfaceCollisions, 1800) + N'.';
			throw 50000, @CollisionErr, 1;
		end;
	end;

	-- Topological order for needed scalar UDFs.
	declare	@UdfLevel int = 1, @UdfAssigned int = 1;
	while @UdfAssigned > 0
	begin
		update u
			set DepLevel = @UdfLevel
		from #NeededUdfs u
		where u.DepLevel is null
			and not exists (
								select	1
								from #NeededUdfDeps d
									inner join #NeededUdfs dep on dep.ObjectID = d.ReferencedID
								where d.ReferencingID = u.ObjectID
									and dep.DepLevel is null
							);
		select	@UdfAssigned = @@rowcount,
				@UdfLevel += 1;
	end;
	update #NeededUdfs set DepLevel = @UdfLevel where DepLevel is null;

	-- Print clear messages for skipped unsupported tables.
	if exists (select 1 from #CopyTables where Action = 'Unsupported')
	begin
		declare	@SkipMsg nvarchar(max);
		declare cSkipTbl cursor local static forward_only read_only for
			select	N'Skipping unsupported table ' + QuotedName + N': ' + isnull(Reason, 'Unsupported') + N'.'
			from #CopyTables
			where Action = 'Unsupported'
			order by SchemaName, TableName;
		open cSkipTbl;
		fetch next from cSkipTbl into @SkipMsg;
		while @@fetch_status = 0
		begin
			print @SkipMsg;
			fetch next from cSkipTbl into @SkipMsg;
		end;
		close cSkipTbl;
		deallocate cSkipTbl;
	end;

	-- Preview plan (@ShowPlan in (1, 2)) without mutating either database or Sync metadata.
	if @PlanMode in (1, 2)
	begin
		create table #Plan (Ordinal int identity(1, 1) not null primary key, PartName varchar(40) not null, Definition nvarchar(max) not null);

		if @DbCTEnabled = 0
			insert into #Plan (PartName, Definition)
				values ('Warning', N'DBChangeTrackingDisabled: enable database-level Change Tracking on ' + quotename(@SourceDatabase) + N' before executing Prepare.');

		declare	@SubJson nvarchar(max);
		exec z.usp_CopySchema @SourceDatabaseName = @SourceDatabase, @TargetDatabaseName = @TargetDatabase, @ExcludeSchemaZ = @SkipSchemaZ, @ShowPlan = 2, @PlanJson = @SubJson output;
		insert into #Plan (PartName, Definition)
			select	PartName, Definition from openjson(@SubJson) with (Ordinal int, PartName varchar(40), Definition nvarchar(max)) order by Ordinal;

		exec z.usp_CopyXmlSchemaCollection @SourceDatabaseName = @SourceDatabase, @TargetDatabaseName = @TargetDatabase, @ExcludeSchemaZ = @SkipSchemaZ, @ShowPlan = 2, @PlanJson = @SubJson output;
		insert into #Plan (PartName, Definition)
			select	PartName, Definition from openjson(@SubJson) with (Ordinal int, PartName varchar(40), Definition nvarchar(max)) order by Ordinal;

		exec z.usp_CopyUserType @SourceDatabaseName = @SourceDatabase, @TargetDatabaseName = @TargetDatabase, @IncludeAliasTypes = 1, @IncludeTableTypes = 0, @ExcludeSchemaZ = @SkipSchemaZ, @ShowPlan = 2, @PlanJson = @SubJson output;
		insert into #Plan (PartName, Definition)
			select	PartName, Definition from openjson(@SubJson) with (Ordinal int, PartName varchar(40), Definition nvarchar(max)) order by Ordinal;

		exec z.usp_CopyPartitionFunction @SourceDatabaseName = @SourceDatabase, @TargetDatabaseName = @TargetDatabase, @ExcludeSchemaZ = @SkipSchemaZ, @ShowPlan = 2, @PlanJson = @SubJson output;
		insert into #Plan (PartName, Definition)
			select	PartName, Definition from openjson(@SubJson) with (Ordinal int, PartName varchar(40), Definition nvarchar(max)) order by Ordinal;

		exec z.usp_CopyPartitionScheme @SourceDatabaseName = @SourceDatabase, @TargetDatabaseName = @TargetDatabase, @ExcludeSchemaZ = @SkipSchemaZ, @ShowPlan = 2, @PlanJson = @SubJson output;
		insert into #Plan (PartName, Definition)
			select	PartName, Definition from openjson(@SubJson) with (Ordinal int, PartName varchar(40), Definition nvarchar(max)) order by Ordinal;

		insert into #Plan (PartName, Definition)
			select	'Prerequisite Scalar UDF', N'Copy scalar UDF ' + quotename(SchemaName) + N'.' + quotename(UdfName)
			from #NeededUdfs
			order by DepLevel, SchemaName, UdfName;

		insert into #Plan (PartName, Definition)
			select	case Action
						when 'CopyTable' then 'Prepare Table'
						when 'SyncPreExistingTable' then 'Prepare Pre-Existing Table'
						when 'AlreadyPrepared' then 'Already Prepared'
						else 'Skip Unsupported Table'
					end,
					QuotedName + N' (Rows=' + cast([RowCount] as nvarchar(30))
					+ isnull(N', Reason=' + Reason, N'') + N')'
			from #CopyTables
			order by case Action when 'CopyTable' then 1 when 'SyncPreExistingTable' then 2 when 'AlreadyPrepared' then 3 else 4 end,
					 [RowCount] desc, SchemaName, TableName;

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
	-- Execution (@ShowPlan = 0)
	-- =========================================================================
	-- 1. Resolve or register same-instance SyncConnections for Source and Target.
	declare	@SourceConnID int, @TargetConnID int, @ConnLoop int = 1, @LoopDb sysname, @LoopConnID int, @LocalConnActive bit;
	begin tran;
	while @ConnLoop <= 2
	begin
		select	@LoopDb = iif(@ConnLoop = 1, @SourceDatabase, @TargetDatabase),
				@LoopConnID = null;

		if db_id(@LoopDb) = db_id()
		begin
			select	@LocalConnActive = IsActive
			from z.SyncConnection with (updlock, holdlock)
			where ConnectionID = 1;
			if @@rowcount = 0
				insert into z.SyncConnection (ConnectionID, Name) values (1, N'local');
			else if @LocalConnActive = 0
				throw 50000, 'Local SyncConnection (ConnectionID = 1) is inactive.', 1;
			select	@LoopConnID = 1;
		end
		else
		begin
			select top (1) @LoopConnID = ConnectionID
			from z.SyncConnection with (updlock, holdlock)
			where ConnectionString is null
				and DatabaseName = @LoopDb
				and datalength(DatabaseName) = datalength(@LoopDb)
				and IsActive = 1
			order by ConnectionID;

			if @LoopConnID is null
			begin
				select	@LoopConnID = isnull(max(ConnectionID), 1) + 1
				from z.SyncConnection with (updlock, holdlock);

				declare	@ConnName nvarchar(128) = null;
				if datalength(@LoopDb) = datalength(trim(@LoopDb))
					and @LoopDb <> N''
					and not exists (select 1 from z.SyncConnection where Name = @LoopDb)
					select	@ConnName = @LoopDb;
				else
				begin
					declare	@ConnBase nvarchar(100) = isnull(nullif(trim(@LoopDb), N''), N'DB');
					select	@ConnName = left(N'Local_' + @ConnBase, 100) + N'_' + cast(@LoopConnID as nvarchar(20));
					while exists (select 1 from z.SyncConnection where Name = @ConnName)
						select	@ConnName = left(N'Local_' + @ConnBase, 90) + N'_' + left(replace(convert(nvarchar(36), newid()), N'-', N''), 32);
				end;

				insert into z.SyncConnection (ConnectionID, Name, DatabaseName, IsActive)
					values (@LoopConnID, @ConnName, @LoopDb, 1);
			end;
		end;

		if @ConnLoop = 1 select @SourceConnID = @LoopConnID;
		else select @TargetConnID = @LoopConnID;
		select	@ConnLoop += 1;
	end;
	commit;

	-- 2. Resolve, validate, reactivate, or create the CopyDatabase SyncPublication.
	declare	@ExistingPubID int, @ExistingPubName nvarchar(128), @ExistingPubDesc nvarchar(max),
			@ExistingSrcConnID int, @ExistingTgtConnID int, @ExistingPubActive bit;

	begin tran;
	if @PublicationID is not null
	begin
		select	@ExistingPubID = PublicationID, @ExistingPubName = Name, @ExistingPubDesc = Description,
				@ExistingSrcConnID = SourceConnectionID, @ExistingTgtConnID = TargetConnectionID, @ExistingPubActive = IsActive
		from z.SyncPublication with (updlock, holdlock)
		where PublicationID = @PublicationID;

		if @ExistingPubID is null
			throw 50000, 'Could not find the Sync publication.', 1;
		if @PublicationName is not null and @ExistingPubName <> @PublicationName
			throw 50000, '@PublicationID and @PublicationName refer to different publications.', 1;
	end
	else if @PublicationName is not null
		select	@ExistingPubID = PublicationID, @ExistingPubName = Name, @ExistingPubDesc = Description,
				@ExistingSrcConnID = SourceConnectionID, @ExistingTgtConnID = TargetConnectionID, @ExistingPubActive = IsActive
		from z.SyncPublication with (updlock, holdlock)
		where Name = @PublicationName;

	declare	@UnsupportedJson nvarchar(max) = (
												select	SchemaName, TableName, Reason
												from #CopyTables
												where Action = 'Unsupported'
												order by SchemaName, TableName
												for json path
											);
	declare	@CampaignDescription nvarchar(max) = (
													select	N'CopyDatabase' Kind,
															@SourceDatabase SourceDatabase,
															@TargetDatabase TargetDatabase,
															@SkipSchemaZ ExcludeSchemaZ,
															json_query(@UnsupportedJson) UnsupportedTables
													for json path, without_array_wrapper
												);

	if @ExistingPubID is not null
	begin
		if @ExistingPubDesc is null or isjson(@ExistingPubDesc) <> 1 or json_value(@ExistingPubDesc, N'$.Kind') <> N'CopyDatabase'
			throw 50000, 'Existing Sync publication is not a CopyDatabase publication and cannot be reused.', 1;
		if @ExistingSrcConnID <> @SourceConnID or @ExistingTgtConnID <> @TargetConnID
			throw 50000, 'Existing CopyDatabase publication targets different source or target databases.', 1;

		select	@PublicationID = @ExistingPubID,
				@PublicationName = @ExistingPubName;

		update z.SyncPublication
			set Description = @CampaignDescription,
				SourceTransactionIsolationLevel = @NormalizedIsolation,
				IsActive = 1
		where PublicationID = @PublicationID;
	end
	else
	begin
		if @PublicationName is null
			select	@PublicationName = left(N'CopyDB_' + @SourceDatabase + N'_To_' + @TargetDatabase, 90) + N'_' + replace(convert(nvarchar(36), newid()), N'-', N'');

		select	@PublicationID = next value for z.SeqSyncPublication;
		insert into z.SyncPublication(
										PublicationID, Name, Description, SourceConnectionID, SourceTransactionIsolationLevel,
										TargetConnectionID, MaxInitializationTasks, MaxIncrementalTasks, SyncIntervalInSecond, IsActive
									)
			values(
					@PublicationID, @PublicationName, @CampaignDescription, @SourceConnID, @NormalizedIsolation,
					@TargetConnID, 3, 3, 0, 1
				);
	end;
	commit;

	-- 3. Deploy prerequisite metadata to target database idempotently.
	exec z.usp_CopySchema @SourceDatabaseName = @SourceDatabase, @TargetDatabaseName = @TargetDatabase, @ExcludeSchemaZ = @SkipSchemaZ, @ContinueOnError = 0;
	exec z.usp_CopyXmlSchemaCollection @SourceDatabaseName = @SourceDatabase, @TargetDatabaseName = @TargetDatabase, @ExcludeSchemaZ = @SkipSchemaZ, @ContinueOnError = 0;
	exec z.usp_CopyUserType @SourceDatabaseName = @SourceDatabase, @TargetDatabaseName = @TargetDatabase, @IncludeAliasTypes = 1, @IncludeTableTypes = 0, @ExcludeSchemaZ = @SkipSchemaZ, @ContinueOnError = 0;
	exec z.usp_CopyPartitionFunction @SourceDatabaseName = @SourceDatabase, @TargetDatabaseName = @TargetDatabase, @ExcludeSchemaZ = @SkipSchemaZ, @ContinueOnError = 0;
	exec z.usp_CopyPartitionScheme @SourceDatabaseName = @SourceDatabase, @TargetDatabaseName = @TargetDatabase, @ExcludeSchemaZ = @SkipSchemaZ, @ContinueOnError = 0;

	declare	@ObjSchema nvarchar(128), @ObjName nvarchar(128);
	declare cCopyUdf cursor local static forward_only read_only for
		select	SchemaName, UdfName from #NeededUdfs order by DepLevel, SchemaName, UdfName;
	open cCopyUdf;
	fetch next from cCopyUdf into @ObjSchema, @ObjName;
	while @@fetch_status = 0
	begin
		exec z.usp_CopySqlModule @SourceDatabaseName = @SourceDatabase, @TargetDatabaseName = @TargetDatabase, @ObjectTypes = N'FN', @SchemaName = @ObjSchema, @ObjectName = @ObjName, @ExcludeSchemaZ = @SkipSchemaZ, @ContinueOnError = 0;
		fetch next from cCopyUdf into @ObjSchema, @ObjName;
	end;
	close cCopyUdf;
	deallocate cCopyUdf;

	-- 4. Prepare eligible tables in descending RowCount order (largest tables sync first).
	create table #CopySyncSchema(
									ObjectID int null, SchemaName nvarchar(128) null, ObjectName nvarchar(128) null, ColumnName nvarchar(128) null, ColumnID int null,
									PrimaryKeyOrder int null, DataLength smallint not null, DataType nvarchar(171) null, IsNullable bit null, ReadOnly bit null,
									CollationName sysname null, IsIdentity bit null, IsComputed bit null, ComputedColumnDefinition nvarchar(max) null, IsTimestamp bit null,
									SystemType nvarchar(128) null, UserType nvarchar(128) null, MaxLength smallint not null, DataTypeByUserType nvarchar(171) null,
									IsLeadingIndexKey bit not null, LeadingIndexName nvarchar(128) null
								);

	declare	@TblAction varchar(30), @TblSchema nvarchar(128), @TblName nvarchar(128), @TblQuoted nvarchar(520),
			@QuotedInterface nvarchar(520), @TargetTblExists bit,
			@CreateSchema nvarchar(max), @CreateTable nvarchar(max), @CreateInterface nvarchar(max), @CreateTrigger nvarchar(max),
			@ColumnList nvarchar(max), @ColumnListChangeTracking nvarchar(max), @InitialScript nvarchar(max), @FilteredScript nvarchar(max),
			@FirstPkColumn nvarchar(258), @ConfigID int, @ConfigName nvarchar(300), @Now datetime2(7);

	declare cPrepareTables cursor local static forward_only read_only for
		select	Action, SchemaName, TableName, QuotedName
		from #CopyTables
		where Action in ('CopyTable', 'SyncPreExistingTable', 'AlreadyPrepared')
		order by [RowCount] desc, SchemaName, TableName;
	open cPrepareTables;
	fetch next from cPrepareTables into @TblAction, @TblSchema, @TblName, @TblQuoted;
	while @@fetch_status = 0
	begin
		select	@QuotedInterface = quotename(@TblSchema) + N'.' + quotename(N'v_' + @TblName + N'_z_Interface');

		if @TblAction = 'CopyTable'
		begin
			select	@TargetTblExists = 0;
			exec @TargetExec	N'select @Exists = iif(object_id(@TblQuoted, N''U'') is not null, 1, 0);',
								N'@TblQuoted nvarchar(520), @Exists bit output',
								@TblQuoted = @TblQuoted,
								@Exists = @TargetTblExists output;

			if @TargetTblExists = 0
				exec z.usp_CopyTableSchema	@FullSourceTableName = @TblQuoted,
											@FullTargetTableName = @TblQuoted,
											@FileGroupOrPartitionScheme = N'MapByNameWithDefault',
											@DropTargetTableIfExists = 0,
											@CopyIdentity = 1,
											@CopyTableSchema = 1,
											@CopyIndexes = 1,
											@CopyXMLIndexes = 1,
											@CopyDefault = 0,
											@DataCompression = @NormalizedCompression,
											@DatabaseName = @SourceDatabase,
											@TargetDatabaseName = @TargetDatabase;
		end;

		-- Enable table-level Change Tracking on source table if not already enabled.
		exec @SourceExec	N'
if not exists (select 1 from sys.change_tracking_tables where object_id = object_id(@TblQuoted))
begin
	declare	@SQL nvarchar(max) = N''alter table '' + @TblQuoted + N'' enable change_tracking;'';
	exec(@SQL);
end;',
							N'@TblQuoted nvarchar(520)',
							@TblQuoted = @TblQuoted;

		-- Deploy temporary v_<Table>_z_Interface view and INSTEAD OF INSERT trigger in target DB idempotently.
		select	@CreateSchema = null, @CreateTable = null, @CreateInterface = null, @CreateTrigger = null;
		exec z.usp_SyncGenerateScripts	@FullTableName = @TblQuoted,
										@SourceDatabaseName = @SourceDatabase,
										@TargetTableName = @TblQuoted,
										@CreateSchema = @CreateSchema output,
										@CreateTable = @CreateTable output,
										@CreateInterface = @CreateInterface output,
										@CreateTrigger = @CreateTrigger output;

		exec @TargetExec @CreateInterface;
		exec @TargetExec @CreateTrigger;

		if @TblAction <> 'AlreadyPrepared'
		begin
			truncate table #CopySyncSchema;
			insert into #CopySyncSchema
				exec z.usp_SyncGetTableSchema @DatabaseName = @SourceDatabase, @TableName = @TblQuoted;

			delete from #CopySyncSchema
			where IsTimestamp = 1
				or (IsComputed = 1 and PrimaryKeyOrder = 0);

			select top (1) @FirstPkColumn = quotename(ColumnName)
			from #CopySyncSchema
			where PrimaryKeyOrder > 0
			order by ColumnID;

			select	@ColumnList = (
									select	case
												when SystemType = N'xml' then N'cast(a0.' + quotename(ColumnName) + N' as xml) as ' + quotename(ColumnName) + N','
												else N'a0.' + quotename(ColumnName) + N','
											end
									from #CopySyncSchema
									order by ColumnID
									for xml path(''), type
								).value('.', 'nvarchar(max)') + N'cast(0 as bit) __$IsDeleted',
					@ColumnListChangeTracking = (
													select	case
																when PrimaryKeyOrder > 0 then N'isnull(a0.' + quotename(ColumnName) + N', ct.' + quotename(ColumnName) + N') as ' + quotename(ColumnName) + N','
																when SystemType = N'xml' then N'cast(a0.' + quotename(ColumnName) + N' as xml) as ' + quotename(ColumnName) + N','
																else N'a0.' + quotename(ColumnName) + N','
															end
													from #CopySyncSchema
													order by ColumnID
													for xml path(''), type
												).value('.', 'nvarchar(max)')
												+ N'cast(case when ct.SYS_CHANGE_OPERATION = ''D'' or a0.' + @FirstPkColumn + N' is null then 1 else 0 end as bit) __$IsDeleted';

			select	@InitialScript = N'select ' + @ColumnList + N' from ' + @TblQuoted + N' a0;',
					@FilteredScript = N'select ' + @ColumnListChangeTracking + N'
from changetable(changes ' + @TblQuoted + N', @Param3Bigint) ct
	left outer join ' + @TblQuoted + N' a0 on '
									+ stuff((
												select	N' and a0.' + quotename(ColumnName) + N' = ct.' + quotename(ColumnName)
												from #CopySyncSchema
												where PrimaryKeyOrder > 0
												order by ColumnID
												for xml path(''), type
											).value('.', 'nvarchar(max)'), 1, 5, N'') + N'
order by ct.SYS_CHANGE_VERSION, __$IsDeleted desc;';

			select	@ConfigID = next value for z.SeqSyncConfig;
			select	@ConfigName = z.fn_SyncGetConfigName(@PublicationID, @TblQuoted);
			if exists (select 1 from z.SyncConfig where Name = @ConfigName)
				select	@ConfigName = left(@ConfigName, 279) + N'-' + cast(@ConfigID as nvarchar(20));

			insert into z.SyncConfig(
										ConfigID, PublicationID, Name, InitializationScript, FilterID, FilteredScript,
										Param1, Param2, TargetObject, BatchSize, InitDeltaIntervalInSecond, IsActive
									)
				values(
						@ConfigID, @PublicationID, @ConfigName, @InitialScript, @FilterID, @FilteredScript,
						@TblQuoted, @TblQuoted, @QuotedInterface, @EffectiveBatchSize, @EffectiveInitDeltaInterval, 1
					);

			select	@Now = sysdatetime();
			exec z.usp_UpdateSyncProgress	@ConfigID = @ConfigID,
											@Param5 = N'Prepared',
											@EndDate = @Now,
											@IsInitializationCompleted = 0;
		end;

		fetch next from cPrepareTables into @TblAction, @TblSchema, @TblName, @TblQuoted;
	end;
	close cPrepareTables;
	deallocate cPrepareTables;

	declare	@UnsupportedCount int = (select count(*) from #CopyTables where Action = 'Unsupported');
	if @UnsupportedCount > 0
		print 'Prepared database copy with ' + cast(@UnsupportedCount as varchar(20)) + ' unsupported table(s) skipped.';
end
go
