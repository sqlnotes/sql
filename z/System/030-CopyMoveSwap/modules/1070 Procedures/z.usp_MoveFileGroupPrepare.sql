/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/030-CopyMoveSwap/modules/1070%20Procedures/z.usp_MoveFileGroupPrepare.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/030-CopyMoveSwap/docs/move-filegroup.md#zusp_movefilegroupprepare

Discovers non-system objects on a source filegroup and prepares a MoveTable campaign under
a single SyncPublication to move all supported single-filegroup non-partitioned and
partitioned tables to a target filegroup. Unsupported objects (such as mixed-filegroup
tables/schemes, tables without a primary key, and indexed views) do not block preparation:
they are reported on @ShowPlan = 1 and optionally recorded in z.SyncPublication.Description.
*/
create or alter procedure z.usp_MoveFileGroupPrepare
(
	@SourceFileGroup nvarchar(128),
	@TargetFileGroup nvarchar(128),
	@PublicationName nvarchar(128) = null,
	@PublicationID int = null output,
	@DataCompression varchar(20) = null,
	@BatchSize int = 1500,
	@InitDeltaIntervalInSecond int = 0,
	@SourceTransactionIsolationLevel varchar(32) = 'read committed',
	@RecordUnsupported bit = 0,
	@DatabaseName nvarchar(max) = null,
	@ShowPlan bit = 0
)
as
begin
	set nocount, xact_abort on;
	declare	@IsShowPlan bit = isnull(@ShowPlan, 0),
			@IsRecordUnsupported bit = isnull(@RecordUnsupported, 0),
			@CleanSourceFG nvarchar(128) = nullif(trim(@SourceFileGroup), N''),
			@CleanTargetFG nvarchar(128) = nullif(trim(@TargetFileGroup), N''),
			@NormalizedCompression varchar(20) = upper(nullif(trim(@DataCompression), '')),
			@NormalizedIsolation varchar(32) = lower(nullif(trim(@SourceTransactionIsolationLevel), '')),
			@EffectiveBatchSize int = isnull(@BatchSize, 1500),
			@EffectiveInitDeltaInterval int = isnull(@InitDeltaIntervalInSecond, 0);

	if @CleanSourceFG is null or parsename(@CleanSourceFG, 2) is not null
		throw 50000, '@SourceFileGroup must identify an existing writable ROWS filegroup in the target database.', 1;
	if @CleanTargetFG is null or parsename(@CleanTargetFG, 2) is not null
		throw 50000, '@TargetFileGroup must identify an existing writable ROWS filegroup in the target database.', 1;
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

	if not exists (select 1 from z.SyncFilter where Name = N'ChangeTracking')
		throw 50000, 'Run the Sync filter data initializer before preparing a filegroup move.', 1;

	declare	@TargetDatabase sysname = z.fn_ResolveDatabaseName(@DatabaseName);
	if @TargetDatabase is null
		throw 50000, '@DatabaseName must identify an existing online accessible database.', 1;

	declare	@DatabaseExecutor nvarchar(300) = quotename(@TargetDatabase) + N'.sys.sp_executesql',
			@IsLocalHostDb bit = iif(db_id(@TargetDatabase) = db_id(), 1, 0),
			@SourceDS int, @SourceFGName nvarchar(128), @SourceFGReadOnly bit, @SourceFGIsDefault bit,
			@TargetDS int, @TargetFGName nvarchar(128), @TargetFGReadOnly bit,
			@DbCTEnabled bit, @HasActiveDdlTrigger bit;

	exec @DatabaseExecutor	N'
declare	@UnquotedSrc nvarchar(128) = parsename(@CleanSourceFG, 1),
		@UnquotedTgt nvarchar(128) = parsename(@CleanTargetFG, 1);

select	@SourceDS = fg.data_space_id,
		@SourceFGName = fg.name,
		@SourceFGReadOnly = fg.is_read_only,
		@SourceFGIsDefault = fg.is_default
from sys.filegroups fg
where fg.type = ''FG''
	and (
			(fg.name = @CleanSourceFG and datalength(fg.name) = datalength(@CleanSourceFG))
			or (@UnquotedSrc is not null and fg.name = @UnquotedSrc and datalength(fg.name) = datalength(@UnquotedSrc))
		);

select	@TargetDS = fg.data_space_id,
		@TargetFGName = fg.name,
		@TargetFGReadOnly = fg.is_read_only
from sys.filegroups fg
where fg.type = ''FG''
	and (
			(fg.name = @CleanTargetFG and datalength(fg.name) = datalength(@CleanTargetFG))
			or (@UnquotedTgt is not null and fg.name = @UnquotedTgt and datalength(fg.name) = datalength(@UnquotedTgt))
		);

select	@DbCTEnabled = iif(exists (select 1 from sys.change_tracking_databases where database_id = db_id()), 1, 0),
		@HasActiveDdlTrigger = iif(exists (select 1 from sys.triggers where parent_class = 0 and is_disabled = 0), 1, 0);',
							N'@CleanSourceFG nvarchar(128), @CleanTargetFG nvarchar(128), @SourceDS int output, @SourceFGName nvarchar(128) output, @SourceFGReadOnly bit output, @SourceFGIsDefault bit output, @TargetDS int output, @TargetFGName nvarchar(128) output, @TargetFGReadOnly bit output, @DbCTEnabled bit output, @HasActiveDdlTrigger bit output',
							@CleanSourceFG = @CleanSourceFG,
							@CleanTargetFG = @CleanTargetFG,
							@SourceDS = @SourceDS output,
							@SourceFGName = @SourceFGName output,
							@SourceFGReadOnly = @SourceFGReadOnly output,
							@SourceFGIsDefault = @SourceFGIsDefault output,
							@TargetDS = @TargetDS output,
							@TargetFGName = @TargetFGName output,
							@TargetFGReadOnly = @TargetFGReadOnly output,
							@DbCTEnabled = @DbCTEnabled output,
							@HasActiveDdlTrigger = @HasActiveDdlTrigger output;

	if @SourceDS is null
		throw 50000, '@SourceFileGroup must identify an existing ROWS filegroup in the target database.', 1;
	if @TargetDS is null
		throw 50000, '@TargetFileGroup must identify an existing ROWS filegroup in the target database.', 1;
	if @SourceDS = @TargetDS
		throw 50000, '@SourceFileGroup and @TargetFileGroup must be different filegroups.', 1;
	if @SourceFGReadOnly = 1
		throw 50000, '@SourceFileGroup cannot be read-only.', 1;
	if @TargetFGReadOnly = 1
		throw 50000, '@TargetFileGroup cannot be read-only.', 1;

	-- Pre-resolve any existing target publication (read-only lookup used by both @ShowPlan = 1 and resume checks).
	declare	@LookupConnID int, @LookupPubID int, @LookupPubDesc nvarchar(max);
	if @IsLocalHostDb = 1
		select	@LookupConnID = 1;
	else
		select top (1) @LookupConnID = ConnectionID
		from z.SyncConnection
		where ConnectionString is null
			and DatabaseName = @TargetDatabase
			and datalength(DatabaseName) = datalength(@TargetDatabase)
			and IsActive = 1
		order by ConnectionID;

	if @PublicationID is not null
		select	@LookupPubID = PublicationID, @LookupPubDesc = Description
		from z.SyncPublication
		where PublicationID = @PublicationID;
	else if @PublicationName is not null
		select	@LookupPubID = PublicationID, @LookupPubDesc = Description
		from z.SyncPublication
		where Name = @PublicationName;

	create table #FGSchemes(
								DataSpaceID int not null primary key, SchemeName nvarchar(128) not null, FunctionID int not null, FunctionName nvarchar(128) not null,
								Fanout int not null, DestinationCount int not null, ActiveSourcePartCount int not null, IsSingleSourceFG bit not null,
								HasUserConsumers bit not null default (0), NewSchemeName nvarchar(128), ReusedExistingClone bit not null default (0)
							);
	create table #FGObjects(
								ItemID int identity(1, 1) not null primary key, ObjectClass varchar(20) not null, ObjectID int, SchemaName nvarchar(128), ObjectName nvarchar(128),
								QuotedName nvarchar(520), BaseSchemeID int, PartitionSchemeName nvarchar(128), PartColName nvarchar(128),
								Action varchar(30) not null, TargetPlacement nvarchar(600), [RowCount] bigint not null default (0),
								Reason varchar(40), HasPreExistingCT bit not null default (0), Warning nvarchar(200)
							);
	create table #ExistingClones (OldScheme nvarchar(128) not null, NewScheme nvarchar(128) not null);

	if @LookupPubDesc is not null and isjson(@LookupPubDesc) = 1
		insert into #ExistingClones (OldScheme, NewScheme)
			select	OldScheme, NewScheme
			from openjson(@LookupPubDesc, N'$.PartitionSchemes') with (
				OldScheme nvarchar(128) '$.OldScheme',
				NewScheme nvarchar(128) '$.NewScheme'
			)
			where OldScheme is not null and NewScheme is not null;

	-- Discover all non-system tables, indexed views, and partition schemes referencing @SourceDS.
	declare	@DiscoverSQL nvarchar(max) = N'
insert into #FGSchemes(
							DataSpaceID, SchemeName, FunctionID, FunctionName, Fanout,
							DestinationCount, ActiveSourcePartCount, IsSingleSourceFG
						)
	select	ps.data_space_id,
			ps.name,
			pf.function_id,
			pf.name,
			pf.fanout,
			count(*),
			sum(case when d.destination_id <= pf.fanout and d.data_space_id = @SourceDS then 1 else 0 end),
			iif(sum(case when d.data_space_id <> @SourceDS then 1 else 0 end) = 0, 1, 0)
	from sys.partition_schemes ps
		inner join sys.partition_functions pf on pf.function_id = ps.function_id
		inner join sys.destination_data_spaces d on d.partition_scheme_id = ps.data_space_id
	where exists (select 1 from sys.destination_data_spaces d2 where d2.partition_scheme_id = ps.data_space_id and d2.data_space_id = @SourceDS)
	group by ps.data_space_id, ps.name, pf.function_id, pf.name, pf.fanout;

update s
	set HasUserConsumers = iif(exists (
											select	1
											from sys.indexes i
												inner join sys.objects o on o.object_id = i.object_id
											where i.data_space_id = s.DataSpaceID
												and o.is_ms_shipped = 0
												and o.type in (''U'', ''V'')
												and schema_name(o.schema_id) not in (N''sys'', N''INFORMATION_SCHEMA'')
										), 1, 0)
from #FGSchemes s;

create table #CandidateTables (ObjectID int not null primary key);
insert into #CandidateTables (ObjectID)
	select distinct t.object_id
	from sys.tables t
		left join sys.indexes i on i.object_id = t.object_id
		left join #FGSchemes s on s.DataSpaceID = i.data_space_id and s.ActiveSourcePartCount > 0
	where t.is_ms_shipped = 0
		and schema_name(t.schema_id) not in (N''sys'', N''INFORMATION_SCHEMA'')
		and (
				i.data_space_id = @SourceDS
				or t.lob_data_space_id = @SourceDS
				or s.DataSpaceID is not null
			);

;with TableFacts as
(
	select	t.object_id ObjectID,
			schema_name(t.schema_id) SchemaName,
			t.name TableName,
			quotename(schema_name(t.schema_id)) + N''.'' + quotename(t.name) QuotedName,
			bi.index_id BaseIndexID,
			bi.type BaseIndexType,
			bi.data_space_id BaseDataSpaceID,
			ps.data_space_id BaseSchemeID,
			ps.name BaseSchemeName,
			fgs.IsSingleSourceFG BaseSchemeSingleFG,
			col_name(t.object_id, bpc.column_id) PartColName,
			bpc.column_id BasePartColID,
			t.lob_data_space_id LobDataSpaceID,
			iif(@IsLocalHostDb = 1 and schema_name(t.schema_id) = N''z'', 1, 0) IsSchemaZHost,
			iif(
					t.is_memory_optimized = 1 or t.temporal_type <> 0 or t.is_filetable = 1 or t.is_node = 1 or t.is_edge = 1
					or t.filestream_data_space_id <> 0 or t.is_tracked_by_cdc = 1 or t.is_replicated = 1
					or t.is_merge_published = 1 or t.is_sync_tran_subscribed = 1 or t.is_published = 1
					or exists (select 1 from sys.fulltext_indexes ft where ft.object_id = t.object_id),
					1, 0
				) HasUnsupportedTableFeature,
			iif(
					exists (select 1 from sys.indexes pk where pk.object_id = t.object_id and pk.is_primary_key = 1)
					and not exists (
										select	1
										from sys.indexes pk
											inner join sys.index_columns pkc on pkc.object_id = pk.object_id and pkc.index_id = pk.index_id and pkc.key_ordinal > 0
											inner join sys.columns c on c.object_id = pkc.object_id and c.column_id = pkc.column_id
										where pk.object_id = t.object_id
											and pk.is_primary_key = 1
											and c.system_type_id = 189
									),
					1, 0
				) HasValidPK,
			iif(
					ps.data_space_id is null
					and (
							exists (select 1 from sys.indexes ix where ix.object_id = t.object_id and ix.type in (0, 1, 2, 5, 6) and ix.data_space_id <> @SourceDS)
							or (t.lob_data_space_id <> 0 and t.lob_data_space_id <> @SourceDS)
						),
					1, 0
				) IsMixedNonPartitioned,
			iif(
					ps.data_space_id is not null
					and exists (
									select	1
									from sys.indexes ix
									where ix.object_id = t.object_id
										and ix.type in (1, 2, 5, 6)
										and (
												ix.data_space_id <> ps.data_space_id
												or not exists (
																	select	1
																	from sys.index_columns ic
																	where ic.object_id = ix.object_id
																		and ic.index_id = ix.index_id
																		and ic.partition_ordinal = 1
																		and ic.column_id = bpc.column_id
																)
											)
								),
					1, 0
				) IsUnalignedPartitioned,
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
				) HasUnsupportedColumn,
			iif(
					exists (select 1 from sys.indexes ix where ix.object_id = t.object_id and (ix.type not in (0, 1, 2, 3, 5, 6) or ix.is_disabled = 1 or ix.is_hypothetical = 1))
					or exists (select 1 from sys.xml_indexes xi where xi.object_id = t.object_id and xi.xml_index_type_description not in (''PRIMARY_XML'', ''SECONDARY_XML''))
					or (@NormalizedCompression is not null and @NormalizedCompression <> ''NONE'' and exists (select 1 from sys.xml_indexes xi where xi.object_id = t.object_id))
					or (@NormalizedCompression in (''NONE'', ''ROW'', ''PAGE'') and exists (select 1 from sys.indexes ix where ix.object_id = t.object_id and ix.type in (5, 6)))
					or (@NormalizedCompression in (''COLUMNSTORE'', ''COLUMNSTORE_ARCHIVE'') and exists (select 1 from sys.indexes ix where ix.object_id = t.object_id and ix.type in (0, 1, 2))),
					1, 0
				) HasUnsupportedIndex,
			iif(exists (
							select	1
							from sys.triggers tr
								left join sys.sql_modules m on m.object_id = tr.object_id
							where tr.parent_id = t.object_id
								and tr.is_ms_shipped = 0
								and m.definition is null
						), 1, 0) HasUnsupportedTrigger,
			iif(exists (
							select	1
							from sys.sql_expression_dependencies d
								inner join sys.objects ro on ro.object_id = d.referencing_id
							where d.referenced_id = t.object_id
								and d.is_schema_bound_reference = 1
								and ro.object_id <> t.object_id
								and ro.parent_object_id <> t.object_id
								and ro.type in (''V'', ''FN'', ''IF'', ''TF'', ''FS'', ''FT'')
						), 1, 0) HasSchemaBoundDep,
			iif(exists (select 1 from sys.change_tracking_tables ct where ct.object_id = t.object_id), 1, 0) HasPreExistingCT,
			isnull(sz.RowCnt, 0) RowCnt
	from #CandidateTables ct
		inner join sys.tables t on t.object_id = ct.ObjectID
		inner join sys.indexes bi on bi.object_id = t.object_id and bi.index_id in (0, 1)
		left join sys.partition_schemes ps on ps.data_space_id = bi.data_space_id
		left join #FGSchemes fgs on fgs.DataSpaceID = ps.data_space_id
		left join sys.index_columns bpc on bpc.object_id = t.object_id and bpc.index_id = bi.index_id and bpc.partition_ordinal = 1
		left join (
					select	object_id, sum(rows) RowCnt
					from sys.partitions
					where index_id in (0, 1)
					group by object_id
				  ) sz on sz.object_id = t.object_id
)
insert into #FGObjects(
							ObjectClass, ObjectID, SchemaName, ObjectName, QuotedName,
							BaseSchemeID, PartitionSchemeName, PartColName, Action,
							[RowCount], Reason, HasPreExistingCT
						)
	select	''Table'',
			ObjectID,
			SchemaName,
			TableName,
			QuotedName,
			BaseSchemeID,
			BaseSchemeName,
			PartColName,
			case
				when IsSchemaZHost = 1
					or HasUnsupportedTableFeature = 1
					or HasValidPK = 0
					or IsMixedNonPartitioned = 1
					or (BaseSchemeID is not null and isnull(BaseSchemeSingleFG, 0) = 0)
					or IsUnalignedPartitioned = 1
					or HasUnsupportedColumn = 1
					or HasUnsupportedIndex = 1
					or HasUnsupportedTrigger = 1
					or HasSchemaBoundDep = 1
				then ''Unsupported''
				when BaseSchemeID is not null then ''MovePartitionedTable''
				else ''MoveTable''
			end,
			RowCnt,
			case
				when IsSchemaZHost = 1 then ''SchemaZHostTable''
				when HasUnsupportedTableFeature = 1 then ''UnsupportedTableFeature''
				when HasValidPK = 0 then ''NoPrimaryKey''
				when IsMixedNonPartitioned = 1 or (BaseSchemeID is not null and isnull(BaseSchemeSingleFG, 0) = 0) then ''MixedFileGroup''
				when IsUnalignedPartitioned = 1 then ''UnalignedPartitionedTable''
				when HasUnsupportedColumn = 1 then ''UnsupportedColumn''
				when HasUnsupportedIndex = 1 then ''UnsupportedIndex''
				when HasUnsupportedTrigger = 1 then ''UnsupportedTrigger''
				when HasSchemaBoundDep = 1 then ''SchemaBoundDependency''
			end,
			HasPreExistingCT
	from TableFacts;

-- Optional SQL Server 2022/2025 catalog checks guarded by col_length for 2019 baseline compatibility.
if col_length(N''sys.partitions'', N''xml_compression'') is not null
	exec(N''
update o
	set Action = ''''Unsupported'''',
		Reason = ''''UnsupportedIndex''''
from #FGObjects o
where o.ObjectClass = ''''Table''''
	and o.Action in (''''MoveTable'''', ''''MovePartitionedTable'''')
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
from #FGObjects o
where o.ObjectClass = ''''Table''''
	and o.Action in (''''MoveTable'''', ''''MovePartitionedTable'''')
	and exists (select 1 from sys.index_columns ic where ic.object_id = o.ObjectID and ic.column_store_order_ordinal > 0);'');

if col_length(N''sys.index_columns'', N''data_clustering_ordinal'') is not null
	exec(N''
update o
	set Action = ''''Unsupported'''',
		Reason = ''''UnsupportedIndex''''
from #FGObjects o
where o.ObjectClass = ''''Table''''
	and o.Action in (''''MoveTable'''', ''''MovePartitionedTable'''')
	and exists (select 1 from sys.index_columns ic where ic.object_id = o.ObjectID and ic.data_clustering_ordinal > 0);'');

-- Non-system indexed views touching @SourceDS directly or via a partition scheme with active partitions on @SourceDS.
insert into #FGObjects(
							ObjectClass, ObjectID, SchemaName, ObjectName, QuotedName,
							BaseSchemeID, PartitionSchemeName, Action, [RowCount], Reason
						)
	select	''IndexedView'',
			v.object_id,
			schema_name(v.schema_id),
			v.name,
			quotename(schema_name(v.schema_id)) + N''.'' + quotename(v.name),
			ps.data_space_id,
			ps.name,
			''Unsupported'',
			isnull(sz.RowCnt, 0),
			''IndexedView''
	from sys.views v
		inner join sys.indexes bi on bi.object_id = v.object_id and bi.index_id = 1
		left join sys.partition_schemes ps on ps.data_space_id = bi.data_space_id
		outer apply (
						select	sum(p.rows) RowCnt
						from sys.partitions p
						where p.object_id = v.object_id
							and p.index_id = 1
					) sz
	where v.is_ms_shipped = 0
		and schema_name(v.schema_id) not in (N''sys'', N''INFORMATION_SCHEMA'')
		and exists (
						select	1
						from sys.indexes ix
							left join #FGSchemes s on s.DataSpaceID = ix.data_space_id and s.ActiveSourcePartCount > 0
						where ix.object_id = v.object_id
							and (ix.data_space_id = @SourceDS or s.DataSpaceID is not null)
					);

-- Empty single-FG schemes and multi-FG schemes with no active table/view rows already reported (e.g. NEXT USED only or empty).
insert into #FGObjects(
							ObjectClass, ObjectName, BaseSchemeID, PartitionSchemeName, Action, Reason
						)
	select	''PartitionScheme'',
			s.SchemeName,
			s.DataSpaceID,
			s.SchemeName,
			''Unsupported'',
			case
				when s.IsSingleSourceFG = 1 then ''EmptyPartitionScheme''
				else ''MixedFileGroupPartitionScheme''
			end
	from #FGSchemes s
	where (s.IsSingleSourceFG = 1 and s.HasUserConsumers = 0)
		or (s.IsSingleSourceFG = 0 and (s.HasUserConsumers = 0 or s.ActiveSourcePartCount = 0));';

	exec @DatabaseExecutor	@DiscoverSQL,
							N'@SourceDS int, @IsLocalHostDb bit, @NormalizedCompression varchar(20)',
							@SourceDS = @SourceDS,
							@IsLocalHostDb = @IsLocalHostDb,
							@NormalizedCompression = @NormalizedCompression;

	-- Check active prepared configs in host DB (resume idempotency vs active move in another publication).
	if @LookupConnID is not null
	begin
		update o
			set Action = case
							when c.PublicationID = @LookupPubID then 'AlreadyPrepared'
							else 'Unsupported'
						 end,
				Reason = case
							when c.PublicationID = @LookupPubID then null
							else 'ActiveMoveExists'
						 end
		from #FGObjects o
			inner join z.SyncConfig c on try_convert(nvarchar(520), c.Param1) collate Latin1_General_100_BIN2 = o.QuotedName collate Latin1_General_100_BIN2
			inner join z.SyncPublication pub on pub.PublicationID = c.PublicationID
			inner join z.SyncProgress g on g.ConfigID = c.ConfigID
		where o.ObjectClass = 'Table'
			and o.Action in ('MoveTable', 'MovePartitionedTable')
			and pub.SourceConnectionID = @LookupConnID
			and c.IsActive = 1
			and pub.IsActive = 1
			and try_convert(nvarchar(50), g.Param5) = N'Prepared';
	end;

	-- Assign cloned partition scheme names for single-FG schemes that have at least one eligible partitioned table.
	declare	@UtcNow datetime2(6) = sysutcdatetime(),
			@UtcStamp nvarchar(22);
	select	@UtcStamp = convert(nvarchar(8), @UtcNow, 112)
						+ replace(convert(nvarchar(8), @UtcNow, 108), N':', N'')
						+ N'_' + right(N'000000' + cast(datepart(microsecond, @UtcNow) as nvarchar(6)), 6);

	if exists (select 1 from #ExistingClones)
		exec @DatabaseExecutor	N'
update s
	set NewSchemeName = ec.NewScheme,
		ReusedExistingClone = 1
from #FGSchemes s
	inner join #ExistingClones ec on ec.OldScheme collate Latin1_General_100_BIN2 = s.SchemeName collate Latin1_General_100_BIN2
where s.IsSingleSourceFG = 1
	and exists (select 1 from sys.partition_schemes ps where ps.name collate Latin1_General_100_BIN2 = ec.NewScheme collate Latin1_General_100_BIN2 and ps.function_id = s.FunctionID);';

	declare	@SchemeDS int, @OldPSName nvarchar(128), @NewPSName nvarchar(128),
			@MoveSuffix nvarchar(30) = N'_Move_' + @UtcStamp,
			@PSSuffixCounter int, @PSExists bit;

	declare cNameSchemes cursor local static forward_only read_only for
		select	s.DataSpaceID, s.SchemeName
		from #FGSchemes s
		where s.IsSingleSourceFG = 1
			and s.NewSchemeName is null
			and exists (select 1 from #FGObjects o where o.BaseSchemeID = s.DataSpaceID and o.Action in ('MovePartitionedTable', 'AlreadyPrepared'))
		order by s.SchemeName;
	open cNameSchemes;
	fetch next from cNameSchemes into @SchemeDS, @OldPSName;
	while @@fetch_status = 0
	begin
		select	@PSSuffixCounter = 0;
		while 1 = 1
		begin
			declare	@PSExtra nvarchar(16) = iif(@PSSuffixCounter = 0, N'', N'_' + cast(@PSSuffixCounter as nvarchar(10)));
			select	@NewPSName = left(@OldPSName, 128 - len(@MoveSuffix) - len(@PSExtra)) + @MoveSuffix + @PSExtra;

			exec @DatabaseExecutor	N'select @PSExists = iif(exists (select 1 from sys.partition_schemes where name = @NewPSName), 1, 0);',
									N'@NewPSName nvarchar(128), @PSExists bit output',
									@NewPSName = @NewPSName,
									@PSExists = @PSExists output;

			if @PSExists = 0
				and not exists (select 1 from #FGSchemes where NewSchemeName = @NewPSName)
				break;
			select	@PSSuffixCounter += 1;
		end;

		update #FGSchemes
			set NewSchemeName = @NewPSName
		where DataSpaceID = @SchemeDS;

		fetch next from cNameSchemes into @SchemeDS, @OldPSName;
	end;
	close cNameSchemes;
	deallocate cNameSchemes;

	-- Populate TargetPlacement and informational Warnings.
	update o
		set TargetPlacement = case
								when o.Action = 'MoveTable' then quotename(@TargetFGName)
								when o.Action = 'MovePartitionedTable' then quotename(s.NewSchemeName) + N'(' + quotename(o.PartColName) + N')'
							  end,
			Warning = nullif(stuff(
									case when @DbCTEnabled = 0 and o.Action in ('MoveTable', 'MovePartitionedTable') then N',DBChangeTrackingDisabled' else N'' end
									+ case when o.HasPreExistingCT = 1 and o.Action in ('MoveTable', 'MovePartitionedTable') then N',PreExistingTableChangeTracking' else N'' end
									+ case when @SourceFGIsDefault = 1 then N',SourceFileGroupIsDefault' else N'' end
									+ case when @HasActiveDdlTrigger = 1 then N',DatabaseDdlTriggerEnabled' else N'' end,
									1, 1, N''
								), N'')
	from #FGObjects o
		left join #FGSchemes s on s.DataSpaceID = o.BaseSchemeID;

	if @IsShowPlan = 1
	begin
		select	ObjectClass,
				SchemaName,
				ObjectName,
				PartitionSchemeName,
				Action,
				TargetPlacement,
				[RowCount],
				Reason,
				Warning
		from #FGObjects
		order by case Action when 'MoveTable' then 1 when 'MovePartitionedTable' then 2 when 'AlreadyPrepared' then 3 else 4 end,
				 SchemaName, ObjectName, PartitionSchemeName;
		return;
	end;

	declare	@EligibleCount int = (select count(*) from #FGObjects where Action in ('MoveTable', 'MovePartitionedTable', 'AlreadyPrepared')),
			@UnsupportedCount int = (select count(*) from #FGObjects where Action = 'Unsupported');

	if @EligibleCount = 0
	begin
		if @UnsupportedCount > 0
			print 'No eligible tables found on source filegroup to move (' + cast(@UnsupportedCount as varchar(20)) + ' unsupported non-system object(s) skipped).';
		else
			print 'No eligible tables found on source filegroup to move.';
		return;
	end;

	begin try
		-- 1. Resolve or register the same-instance SyncConnection and MoveFileGroup SyncPublication.
		declare	@ConnectionID int,
				@AutoPubPrefix nvarchar(90) = left(N'MoveFG_' + isnull(nullif(trim(@TargetDatabase), N''), N'DB') + N'_' + @SourceFGName + N'_' + @TargetFGName, 90);
		exec z.usp_MoveEnsurePublication	@TargetDatabase = @TargetDatabase,
											@CampaignKind = N'MoveFileGroup',
											@NormalizedIsolation = @NormalizedIsolation,
											@AutoNamePrefix = @AutoPubPrefix,
											@SourceFileGroup = @SourceFGName,
											@TargetFileGroup = @TargetFGName,
											@PublicationName = @PublicationName output,
											@PublicationID = @PublicationID output,
											@ConnectionID = @ConnectionID output;

		-- 3. Create cloned partition schemes on the existing partition functions.
		declare	@CreatePSSQL nvarchar(max), @PFName nvarchar(128), @DestCount int;
		declare cCreateSchemes cursor local static forward_only read_only for
			select	NewSchemeName, FunctionName, DestinationCount
			from #FGSchemes
			where NewSchemeName is not null
				and ReusedExistingClone = 0
			order by SchemeName;
		open cCreateSchemes;
		fetch next from cCreateSchemes into @NewPSName, @PFName, @DestCount;
		while @@fetch_status = 0
		begin
			select	@CreatePSSQL = N'create partition scheme ' + quotename(@NewPSName)
									+ N' as partition ' + quotename(@PFName)
									+ N' to (' + stuff(replicate(cast(N', ' + quotename(@TargetFGName) as nvarchar(max)), @DestCount), 1, 2, N'') + N');';
			exec @DatabaseExecutor @CreatePSSQL;
			fetch next from cCreateSchemes into @NewPSName, @PFName, @DestCount;
		end;
		close cCreateSchemes;
		deallocate cCreateSchemes;

		-- 4. Persist MoveFileGroup campaign metadata (and optional non-system unsupported objects) in z.SyncPublication.Description
		--    before per-table preparation so a non-transactional Prepare can cleanly resume or cancel if interrupted mid-batch.
		declare	@SchemesJson nvarchar(max), @UnsupportedJson nvarchar(max), @CampaignDescription nvarchar(max);

		select	@SchemesJson = (
									select	SchemeName OldScheme, NewSchemeName NewScheme
									from (
											select	SchemeName, NewSchemeName
											from #FGSchemes
											where NewSchemeName is not null
											union
											select	ec.OldScheme, ec.NewScheme
											from #ExistingClones ec
											where not exists (select 1 from #FGSchemes s where s.SchemeName collate Latin1_General_100_BIN2 = ec.OldScheme collate Latin1_General_100_BIN2 and s.NewSchemeName is not null)
										) p
									order by SchemeName
									for json path
								);

		if @IsRecordUnsupported = 1 and @UnsupportedCount > 0
			select	@UnsupportedJson = (
											select	ObjectClass,
													SchemaName,
													ObjectName,
													Reason
											from #FGObjects
											where Action = 'Unsupported'
											order by ObjectClass, SchemaName, ObjectName
											for json path
										);

		select	@CampaignDescription = (
											select	N'MoveFileGroup' Kind,
													@SourceFGName SourceFileGroup,
													@TargetFGName TargetFileGroup,
													json_query(isnull(@SchemesJson, N'[]')) PartitionSchemes,
													json_query(@UnsupportedJson) UnsupportedObjects
											for json path, without_array_wrapper
										);

		update z.SyncPublication
			set Description = @CampaignDescription
		where PublicationID = @PublicationID;

		-- 5. Prepare every eligible table via z.usp_MoveTablePrepare (largest row count first).
		declare	@TblQuoted nvarchar(520), @TblTargetPlacement nvarchar(600), @TblReplacement nvarchar(max), @TblConfigID int;
		declare cPrepareTables cursor local static forward_only read_only for
			select	QuotedName, TargetPlacement
			from #FGObjects
			where Action in ('MoveTable', 'MovePartitionedTable')
			order by [RowCount] desc, SchemaName, ObjectName;
		open cPrepareTables;
		fetch next from cPrepareTables into @TblQuoted, @TblTargetPlacement;
		while @@fetch_status = 0
		begin
			select	@TblReplacement = null, @TblConfigID = null;
			exec z.usp_MoveTablePrepare	@PublicationID = @PublicationID output,
										@TableName = @TblQuoted,
										@Replacement = @TblReplacement output,
										@FileGroupOrPartitionScheme = @TblTargetPlacement,
										@DataCompression = @NormalizedCompression,
										@BatchSize = @EffectiveBatchSize,
										@InitDeltaIntervalInSecond = @EffectiveInitDeltaInterval,
										@SourceTransactionIsolationLevel = @NormalizedIsolation,
										@DatabaseName = @TargetDatabase,
										@ConfigID = @TblConfigID output;
			fetch next from cPrepareTables into @TblQuoted, @TblTargetPlacement;
		end;
		close cPrepareTables;
		deallocate cPrepareTables;

		if @UnsupportedCount > 0
			print 'Prepared filegroup move with ' + cast(@UnsupportedCount as varchar(20)) + ' unsupported non-system object(s) skipped.';
	end try
	begin catch
		throw;
	end catch;
end
go
