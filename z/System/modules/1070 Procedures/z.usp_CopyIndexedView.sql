/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/modules/1070%20Procedures/z.usp_CopyIndexedView.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/docs/reference/schema-copy.md#cross-database-metadata-copy-primitives

Scripts or copies indexed views (schema-bound view definition, unique clustered index,
nonclustered indexes, per-partition compression, and disabled index states) from a source
database to a target database using idempotent existence checks. Never creates underlying
base tables.
*/
create or alter procedure z.usp_CopyIndexedView
(
	@SourceDatabaseName nvarchar(max) = null,
	@TargetDatabaseName nvarchar(max) = null,
	@SchemaName nvarchar(258) = null,
	@ViewName nvarchar(258) = null,
	@FileGroupOrPartitionScheme nvarchar(600) = null,
	@DataCompression varchar(20) = null,
	@ExcludeSchemaZ bit = null,
	@ContinueOnError bit = 1,
	@ShowPlan tinyint = 0,
	@PlanJson nvarchar(max) = null output
)
as
begin
	set nocount on;
	declare	@PlanMode tinyint = isnull(@ShowPlan, 0),
			@IsContinue bit = isnull(@ContinueOnError, 1),
			@CleanSchema nvarchar(258) = nullif(trim(@SchemaName), N''),
			@CleanView nvarchar(258) = nullif(trim(@ViewName), N''),
			@CleanPlacement nvarchar(600) = nullif(trim(@FileGroupOrPartitionScheme), N''),
			@NormalizedCompression varchar(20) = upper(nullif(trim(@DataCompression), ''));

	if @PlanMode not in (0, 1, 2)
		throw 50000, '@ShowPlan must be 0, 1, or 2.', 1;
	if @NormalizedCompression is not null and @NormalizedCompression not in ('NONE', 'ROW', 'PAGE')
		throw 50000, '@DataCompression must be NONE, ROW, or PAGE for indexed views.', 1;

	declare	@SourceDatabase sysname = z.fn_ResolveDatabaseName(@SourceDatabaseName);
	if @SourceDatabase is null
		throw 50000, '@SourceDatabaseName must identify an existing online accessible database.', 1;

	declare	@TargetDatabase sysname;
	if @TargetDatabaseName is not null
	begin
		select	@TargetDatabase = z.fn_ResolveDatabaseName(@TargetDatabaseName);
		if @TargetDatabase is null
			throw 50000, '@TargetDatabaseName must identify an existing online accessible database.', 1;
	end;
	if @PlanMode = 0
	begin
		if @TargetDatabase is null
			throw 50000, '@TargetDatabaseName is required when @ShowPlan = 0.', 1;
		if db_id(@SourceDatabase) = db_id(@TargetDatabase)
			throw 50000, '@SourceDatabaseName and @TargetDatabaseName must be different databases.', 1;
	end;

	declare	@SourceExec nvarchar(300) = quotename(@SourceDatabase) + N'.sys.sp_executesql',
			@TargetExec nvarchar(300) = case when @TargetDatabase is not null then quotename(@TargetDatabase) + N'.sys.sp_executesql' end,
			@HasSchemaZ bit = 0;

	if @ExcludeSchemaZ is null and @CleanSchema is null
	begin
		if db_id(@SourceDatabase) = db_id()
			select	@HasSchemaZ = 1;
		else
			exec @SourceExec	N'select @HasSchemaZ = iif(object_id(N''z.Systems'', N''U'') is not null, 1, 0);',
								N'@HasSchemaZ bit output',
								@HasSchemaZ = @HasSchemaZ output;
	end;
	declare	@SkipSchemaZ bit = isnull(@ExcludeSchemaZ, @HasSchemaZ);

	declare	@SourceDefaultFG nvarchar(128), @TargetDefaultFG nvarchar(128);
	exec @SourceExec	N'select @FG = name from sys.filegroups where is_default = 1 and type = ''FG'';',
						N'@FG nvarchar(128) output',
						@FG = @SourceDefaultFG output;
	if @TargetDatabase is not null
		exec @TargetExec	N'select @FG = name from sys.filegroups where is_default = 1 and type = ''FG'';',
							N'@FG nvarchar(128) output',
							@FG = @TargetDefaultFG output;
	else
		select	@TargetDefaultFG = @SourceDefaultFG;

	declare	@PlacementMode varchar(20) = 'MapByName',
			@OverrideFGName nvarchar(128) = null,
			@OverridePSName nvarchar(128) = null,
			@OverridePartCol nvarchar(128) = null,
			@TargetSchemeFanout int = null,
			@OpenParen int = 0,
			@CompKey nvarchar(600) = replace(isnull(@CleanPlacement, N''), N' ', N'');

	if @CleanPlacement is null or @CompKey collate Latin1_General_100_CI_AS = N'MapByNameWithDefault'
		select	@PlacementMode = 'MapByName';
	else if @CompKey collate Latin1_General_100_CI_AS = N'UseSourceObjectFileGroup'
		select	@PlacementMode = 'SourceFG';
	else if @CompKey collate Latin1_General_100_CI_AS = N'UseDefaultDatabaseFileGroup'
		select	@PlacementMode = 'DefaultFG';
	else
	begin
		declare	@ScanPos int = 1, @ScanLen int = len(@CleanPlacement), @InBracket bit = 0, @ScanCh nchar(1);
		while @ScanPos <= @ScanLen
		begin
			select	@ScanCh = substring(@CleanPlacement, @ScanPos, 1);
			if @InBracket = 0 and @ScanCh = N'['
				select	@InBracket = 1, @ScanPos += 1;
			else if @InBracket = 1 and @ScanCh = N']'
			begin
				if @ScanPos < @ScanLen and substring(@CleanPlacement, @ScanPos + 1, 1) = N']'
					select	@ScanPos += 2;
				else
					select	@InBracket = 0, @ScanPos += 1;
			end
			else if @InBracket = 0 and @ScanCh = N'('
			begin
				select	@OpenParen = @ScanPos;
				break;
			end
			else
				select	@ScanPos += 1;
		end;

		if @OpenParen > 1 and right(@CleanPlacement, 1) = N')'
		begin
			declare	@RawPS nvarchar(258) = trim(left(@CleanPlacement, @OpenParen - 1)),
					@RawCol nvarchar(258) = trim(substring(@CleanPlacement, @OpenParen + 1, @ScanLen - @OpenParen - 1));
			select	@OverridePSName = iif(left(@RawPS, 1) = N'[' and right(@RawPS, 1) = N']', parsename(@RawPS, 1), @RawPS),
					@OverridePartCol = iif(left(@RawCol, 1) = N'[' and right(@RawCol, 1) = N']', parsename(@RawCol, 1), @RawCol);
			if nullif(@OverridePSName, N'') is null or nullif(@OverridePartCol, N'') is null
				throw 50000, '@FileGroupOrPartitionScheme must identify an existing filegroup or PartitionScheme(Column).', 1;

			if @TargetDatabase is not null
			begin
				declare	@ResolvedPSName nvarchar(128), @PsHasReadOnly bit = 0;
				exec @TargetExec	N'
select	@ResolvedPSName = ps.name,
		@Fanout = pf.fanout,
		@PsHasReadOnly = iif(exists (
										select	1
										from sys.destination_data_spaces d
											inner join sys.filegroups fg on fg.data_space_id = d.data_space_id
										where d.partition_scheme_id = ps.data_space_id
											and (fg.type <> ''FG'' or fg.is_read_only = 1)
									), 1, 0)
from sys.partition_schemes ps
	inner join sys.partition_functions pf on pf.function_id = ps.function_id
where ps.name = @PSName;',
									N'@PSName nvarchar(128), @ResolvedPSName nvarchar(128) output, @Fanout int output, @PsHasReadOnly bit output',
									@PSName = @OverridePSName,
									@ResolvedPSName = @ResolvedPSName output,
									@Fanout = @TargetSchemeFanout output,
									@PsHasReadOnly = @PsHasReadOnly output;
				if @ResolvedPSName is null
					throw 50000, '@FileGroupOrPartitionScheme must identify an existing filegroup or PartitionScheme(Column) in the target database.', 1;
				if @PsHasReadOnly = 1
					throw 50000, 'Target partition scheme specified in @FileGroupOrPartitionScheme references a read-only or non-ROWS filegroup.', 1;
				select	@OverridePSName = @ResolvedPSName;
			end;
			select	@PlacementMode = 'OverridePS';
		end
		else
		begin
			declare	@UnquotedFG nvarchar(128) = iif(left(@CleanPlacement, 1) = N'[' and right(@CleanPlacement, 1) = N']', parsename(@CleanPlacement, 1), null),
					@CandidateFG nvarchar(128);
			select	@CandidateFG = isnull(@UnquotedFG, @CleanPlacement);
			if @TargetDatabase is not null
			begin
				declare	@ResolvedFGName nvarchar(128), @ResolvedFGReadOnly bit;
				exec @TargetExec	N'
select	@ResolvedFGName = fg.name,
		@IsReadOnly = fg.is_read_only
from sys.filegroups fg
where fg.type = ''FG''
	and fg.name = @CandidateFG;',
									N'@CandidateFG nvarchar(128), @ResolvedFGName nvarchar(128) output, @IsReadOnly bit output',
									@CandidateFG = @CandidateFG,
									@ResolvedFGName = @ResolvedFGName output,
									@IsReadOnly = @ResolvedFGReadOnly output;
				if @ResolvedFGName is null
					throw 50000, '@FileGroupOrPartitionScheme must identify an existing filegroup or PartitionScheme(Column) in the target database.', 1;
				if @ResolvedFGReadOnly = 1
					throw 50000, 'Target filegroup specified in @FileGroupOrPartitionScheme cannot be read-only.', 1;
				select	@OverrideFGName = @ResolvedFGName;
			end
			else
				select	@OverrideFGName = @CandidateFG;
			select	@PlacementMode = 'OverrideFG';
		end;
	end;

	create table #IndexedViews(
								ViewObjectID int not null primary key, SchemaName nvarchar(128) not null, ViewName nvarchar(128) not null,
								QuotedName nvarchar(520) not null, Definition nvarchar(max) not null,
								UsesAnsiNulls bit not null, UsesQuotedIdentifier bit not null, HasFullText bit not null,
								ResolvedPartCol nvarchar(128)
							);
	create table #ViewIndexes(
								Ordinal int identity(1, 1) not null primary key, ViewObjectID int not null, IndexID int not null,
								IndexName nvarchar(128) not null, IndexType tinyint not null, IsUnique bit not null, IsDisabled bit not null,
								KeyCols nvarchar(max) not null, IncludeCols nvarchar(max), Options nvarchar(max) not null,
								SourceFG nvarchar(128), IsDefaultSourceFG bit not null, PartitionSchemeName nvarchar(128),
								PartColName nvarchar(128), SourceFanout int, P1CompDesc nvarchar(20), CompressionClause nvarchar(max)
							);
	create table #SkippedViews (ObjectLabel nvarchar(520) not null, Reason nvarchar(200) not null);
	create table #Script (Ordinal int identity(1, 1) not null primary key, PartName varchar(40) not null, Definition nvarchar(max) not null);

	declare	@MetaSQL nvarchar(max) = N'
declare	@UnquotedSchema nvarchar(128) = iif(left(@CleanSchema, 1) = N''['' and right(@CleanSchema, 1) = N'']'', parsename(@CleanSchema, 1), null),
		@UnquotedView nvarchar(128) = iif(left(@CleanView, 1) = N''['' and right(@CleanView, 1) = N'']'', parsename(@CleanView, 1), null);

insert into #SkippedViews (ObjectLabel, Reason)
	select	quotename(s.name) + N''.'' + quotename(v.name),
			N''Encrypted indexed view (WITH ENCRYPTION) is not supported''
	from sys.views v
		inner join sys.schemas s on s.schema_id = v.schema_id
		inner join sys.indexes ci on ci.object_id = v.object_id and ci.index_id = 1 and ci.is_hypothetical = 0
		left join sys.sql_modules m on m.object_id = v.object_id
	where v.is_ms_shipped = 0
		and s.name not in (N''sys'', N''INFORMATION_SCHEMA'')
		and (@SkipSchemaZ = 0 or s.name <> N''z'')
		and (@CleanSchema is null or s.name = isnull(@UnquotedSchema, @CleanSchema))
		and (@CleanView is null or v.name = isnull(@UnquotedView, @CleanView))
		and m.definition is null
	order by s.name, v.name;

insert into #IndexedViews(
							ViewObjectID, SchemaName, ViewName, QuotedName, Definition,
							UsesAnsiNulls, UsesQuotedIdentifier, HasFullText
						)
	select	v.object_id, s.name, v.name, quotename(s.name) + N''.'' + quotename(v.name), m.definition,
			m.uses_ansi_nulls, m.uses_quoted_identifier,
			iif(exists (select 1 from sys.fulltext_indexes ft where ft.object_id = v.object_id), 1, 0)
	from sys.views v
		inner join sys.schemas s on s.schema_id = v.schema_id
		inner join sys.indexes ci on ci.object_id = v.object_id and ci.index_id = 1 and ci.is_hypothetical = 0
		inner join sys.sql_modules m on m.object_id = v.object_id
	where v.is_ms_shipped = 0
		and m.definition is not null
		and s.name not in (N''sys'', N''INFORMATION_SCHEMA'')
		and (@SkipSchemaZ = 0 or s.name <> N''z'')
		and (@CleanSchema is null or s.name = isnull(@UnquotedSchema, @CleanSchema))
		and (@CleanView is null or v.name = isnull(@UnquotedView, @CleanView))
	order by s.name, v.name;

if @PlacementMode = ''OverridePS''
begin
	update iv
		set ResolvedPartCol = c.name
	from #IndexedViews iv
		inner join sys.columns c on c.object_id = iv.ViewObjectID and c.name = @OverridePartCol;

	if exists (select 1 from #IndexedViews where ResolvedPartCol is null)
		select	@MissingPartCol = 1;
end;

;with PartComp as
(
	select	p.object_id, p.index_id, p.partition_number,
			lower(p.data_compression_desc) CompDesc,
			p.partition_number - row_number() over (partition by p.object_id, p.index_id, p.data_compression_desc order by p.partition_number) Grp
	from sys.partitions p
		inner join #IndexedViews iv on iv.ViewObjectID = p.object_id
	where p.index_id > 0
),
CompRanges as
(
	select	object_id, index_id, CompDesc, min(partition_number) MinPart, max(partition_number) MaxPart
	from PartComp
	group by object_id, index_id, CompDesc, Grp
),
CompByDesc as
(
	select	object_id, index_id, CompDesc,
			string_agg(cast(iif(MinPart = MaxPart, cast(MinPart as nvarchar(10)), cast(MinPart as nvarchar(10)) + N'' to '' + cast(MaxPart as nvarchar(10))) as nvarchar(max)), N'', '') within group (order by MinPart) RangeList,
			min(MinPart) FirstPart
	from CompRanges
	group by object_id, index_id, CompDesc
),
ViewPartComp as
(
	select	object_id, index_id,
			iif(count(*) = 1, N''data_compression = '' + max(CompDesc), string_agg(cast(N''data_compression = '' + CompDesc + N'' on partitions ('' + RangeList + N'')'' as nvarchar(max)), N'', '') within group (order by FirstPart)) CompressionClause
	from CompByDesc
	group by object_id, index_id
)
insert into #ViewIndexes(
							ViewObjectID, IndexID, IndexName, IndexType, IsUnique, IsDisabled,
							KeyCols, IncludeCols, Options, SourceFG, IsDefaultSourceFG,
							PartitionSchemeName, PartColName, SourceFanout, P1CompDesc, CompressionClause
						)
	select	iv.ViewObjectID, i.index_id, i.name, i.type, i.is_unique, i.is_disabled,
			k.KeyCols, inc.IncludeCols,
			N''pad_index = '' + iif(i.is_padded = 1, N''on'', N''off'')
			+ case when i.fill_factor > 0 then N'', fillfactor = '' + convert(nvarchar(3), i.fill_factor) else N'''' end
			+ iif(i.ignore_dup_key = 1, N'', ignore_dup_key = on'', N'''')
			+ N'', allow_row_locks = '' + iif(i.allow_row_locks = 1, N''on'', N''off'')
			+ N'', allow_page_locks = '' + iif(i.allow_page_locks = 1, N''on'', N''off'')
			+ N'', optimize_for_sequential_key = '' + iif(i.optimize_for_sequential_key = 1, N''on'', N''off'')
			+ iif(st.no_recompute = 1, N'', statistics_norecompute = on'', N'', statistics_norecompute = off''),
			fg.name, isnull(fg.is_default, 0), ps.name,
			col_name(i.object_id, pc.column_id), pf.fanout,
			lower(p1.data_compression_desc), vpc.CompressionClause
	from #IndexedViews iv
		inner join sys.indexes i on i.object_id = iv.ViewObjectID and i.index_id > 0 and i.type in (1, 2) and i.is_hypothetical = 0
		left join sys.stats st on st.object_id = i.object_id and st.stats_id = i.index_id
		left join sys.partitions p1 on p1.object_id = i.object_id and p1.index_id = i.index_id and p1.partition_number = 1
		left join ViewPartComp vpc on vpc.object_id = i.object_id and vpc.index_id = i.index_id
		left join sys.filegroups fg on fg.data_space_id = i.data_space_id
		left join sys.partition_schemes ps on ps.data_space_id = i.data_space_id
		left join sys.partition_functions pf on pf.function_id = ps.function_id
		left join sys.index_columns pc on pc.object_id = i.object_id and pc.index_id = i.index_id and pc.partition_ordinal = 1
		cross apply (
						select	string_agg(cast(quotename(col_name(ic.object_id, ic.column_id)) + iif(ic.is_descending_key = 1, N'' desc'', N'' asc'') as nvarchar(max)), N'', '') within group (order by ic.key_ordinal) KeyCols
						from sys.index_columns ic
						where ic.object_id = i.object_id and ic.index_id = i.index_id and ic.key_ordinal > 0
					) k
		outer apply (
						select	string_agg(cast(quotename(col_name(ic.object_id, ic.column_id)) as nvarchar(max)), N'', '') within group (order by ic.index_column_id) IncludeCols
						from sys.index_columns ic
						where ic.object_id = i.object_id and ic.index_id = i.index_id and ic.is_included_column = 1
					) inc
	order by iv.SchemaName, iv.ViewName, i.index_id;';

	declare	@MissingPartCol bit = 0;
	exec @SourceExec	@MetaSQL,
						N'@CleanSchema nvarchar(258), @CleanView nvarchar(258), @SkipSchemaZ bit, @PlacementMode varchar(20), @OverridePartCol nvarchar(128), @MissingPartCol bit output',
						@CleanSchema = @CleanSchema,
						@CleanView = @CleanView,
						@SkipSchemaZ = @SkipSchemaZ,
						@PlacementMode = @PlacementMode,
						@OverridePartCol = @OverridePartCol,
						@MissingPartCol = @MissingPartCol output;

	if @MissingPartCol = 1
		throw 50000, 'Partition column specified in @FileGroupOrPartitionScheme does not exist on one or more selected indexed views.', 1;

	if @PlacementMode = 'MapByName' and @TargetDatabase is not null
	begin
		create table #NeededIVFGs (FGName nvarchar(128) collate Latin1_General_100_BIN2 not null primary key, TargetFGName nvarchar(128) null, IsReadOnly bit null);
		insert into #NeededIVFGs (FGName)
			select distinct SourceFG collate Latin1_General_100_BIN2
			from #ViewIndexes
			where PartitionSchemeName is null
				and IsDefaultSourceFG = 0
				and SourceFG is not null;

		if exists (select 1 from #NeededIVFGs)
		begin
			exec @TargetExec	N'
update n
	set TargetFGName = fg.name,
		IsReadOnly = fg.is_read_only
from #NeededIVFGs n
	inner join sys.filegroups fg on fg.type = ''FG'' and fg.name = n.FGName collate database_default;';

			declare	@InvalidIVFGs nvarchar(max);
			select	@InvalidIVFGs = string_agg(cast(quotename(FGName) + iif(TargetFGName is null, N' (missing)', N' (read-only)') as nvarchar(max)), N', ') within group (order by FGName)
			from #NeededIVFGs
			where TargetFGName is null or IsReadOnly = 1;

			if @InvalidIVFGs is not null
			begin
				declare	@IvFgErr nvarchar(2048) = N'Target database is missing or has read-only filegroup(s) required by indexed view(s): ' + @InvalidIVFGs + N'.';
				throw 50000, @IvFgErr, 1;
			end;

			update vi
				set SourceFG = n.TargetFGName
			from #ViewIndexes vi
				inner join #NeededIVFGs n on n.FGName = vi.SourceFG collate Latin1_General_100_BIN2
			where vi.PartitionSchemeName is null
				and vi.IsDefaultSourceFG = 0;
		end;
	end;

	if exists (select 1 from #SkippedViews)
	begin
		declare	@SkipMsg nvarchar(max);
		declare cSkipView cursor local static forward_only read_only for
			select	N'Skipping indexed view ' + ObjectLabel + N': ' + Reason + N'.'
			from #SkippedViews;
		open cSkipView;
		fetch next from cSkipView into @SkipMsg;
		while @@fetch_status = 0
		begin
			print @SkipMsg;
			fetch next from cSkipView into @SkipMsg;
		end;
		close cSkipView;
		deallocate cSkipView;
	end;

	if exists (select 1 from #IndexedViews where HasFullText = 1)
	begin
		declare	@FtMsg nvarchar(max);
		declare cFtView cursor local static forward_only read_only for
			select	N'Skipping full-text index on indexed view ' + QuotedName + N': Full-text indexes are not supported.'
			from #IndexedViews
			where HasFullText = 1
			order by SchemaName, ViewName;
		open cFtView;
		fetch next from cFtView into @FtMsg;
		while @@fetch_status = 0
		begin
			print @FtMsg;
			fetch next from cFtView into @FtMsg;
		end;
		close cFtView;
		deallocate cFtView;
	end;

	-- Emit per indexed view: View DDL -> Clustered Index -> Nonclustered Indexes -> Disabled states.
	declare	@CurViewID int, @CurSchema nvarchar(128), @CurViewName nvarchar(128), @CurQuoted nvarchar(520), @CurQuotedEsc nvarchar(1040),
			@CurDef nvarchar(max), @CurAnsi bit, @CurQuotedId bit, @CurPartCol nvarchar(128),
			@SetOptions nvarchar(300) = N'set ansi_nulls, quoted_identifier, ansi_padding, ansi_warnings, arithabort, concat_null_yields_null on; set numeric_roundabort off; ';

	declare cViews cursor local static forward_only read_only for
		select	ViewObjectID, SchemaName, ViewName, QuotedName, Definition, UsesAnsiNulls, UsesQuotedIdentifier, ResolvedPartCol
		from #IndexedViews
		order by SchemaName, ViewName;
	open cViews;
	fetch next from cViews into @CurViewID, @CurSchema, @CurViewName, @CurQuoted, @CurDef, @CurAnsi, @CurQuotedId, @CurPartCol;
	while @@fetch_status = 0
	begin
		select	@CurQuotedEsc = replace(@CurQuoted, N'''', N'''''');

		insert into #Script (PartName, Definition)
			values(
					'Indexed View',
					case
						when @CurSchema = N'dbo' then
							N'if object_id(N''' + @CurQuotedEsc + N''', N''V'') is null '
							+ N'exec sys.sp_executesql N''set ansi_nulls ' + iif(@CurAnsi = 1, N'on', N'off')
							+ N'; set quoted_identifier ' + iif(@CurQuotedId = 1, N'on', N'off')
							+ N'; exec(@Def);'', N''@Def nvarchar(max)'', @Def = N''' + replace(@CurDef, N'''', N'''''') + N''';'
						else
							N'if object_id(N''' + @CurQuotedEsc + N''', N''V'') is null begin '
							+ N'declare @__zDefSch sysname = schema_name(); '
							+ N'declare @__zPreID int = object_id(quotename(@__zDefSch) + N''.'' + quotename(N''' + replace(@CurViewName, N'''', N'''''') + N'''), N''V''); '
							+ N'exec sys.sp_executesql N''set ansi_nulls ' + iif(@CurAnsi = 1, N'on', N'off')
							+ N'; set quoted_identifier ' + iif(@CurQuotedId = 1, N'on', N'off')
							+ N'; exec(@Def);'', N''@Def nvarchar(max)'', @Def = N''' + replace(@CurDef, N'''', N'''''') + N'''; '
							+ N'if object_id(N''' + @CurQuotedEsc + N''', N''V'') is null '
							+ N'and @__zPreID is null '
							+ N'and object_id(quotename(@__zDefSch) + N''.'' + quotename(N''' + replace(@CurViewName, N'''', N'''''') + N'''), N''V'') is not null begin '
							+ N'declare @__zXfer nvarchar(max) = N''alter schema ' + replace(quotename(@CurSchema), N'''', N'''''') + N' transfer '' + quotename(@__zDefSch) + N''.'' + quotename(N''' + replace(@CurViewName, N'''', N'''''') + N''') + N'';''; exec(@__zXfer); end; end;'
					end
				);

		insert into #Script (PartName, Definition)
			select	'Indexed View Index',
					case
						when IndexID = 1 then
							N'if object_id(N''' + @CurQuotedEsc + N''', N''V'') is not null '
							+ N'and not exists (select 1 from sys.indexes where object_id = object_id(N''' + @CurQuotedEsc + N''') and (index_id = 1 or name = N''' + replace(IndexName, N'''', N'''''') + N''')) '
						else
							N'if object_id(N''' + @CurQuotedEsc + N''', N''V'') is not null '
							+ N'and exists (select 1 from sys.indexes where object_id = object_id(N''' + @CurQuotedEsc + N''') and index_id = 1 and is_disabled = 0) '
							+ N'and not exists (select 1 from sys.indexes where object_id = object_id(N''' + @CurQuotedEsc + N''') and name = N''' + replace(IndexName, N'''', N'''''') + N''') '
					end
					+ N'exec sys.sp_executesql N''' + @SetOptions + N'exec(@Def);'', N''@Def nvarchar(max)'', @Def = N'''
					+ replace(
								N'create ' + iif(IsUnique = 1, N'unique ', N'')
								+ iif(IndexType = 1, N'clustered', N'nonclustered')
								+ N' index ' + quotename(IndexName)
								+ N' on ' + @CurQuoted
								+ N' (' + KeyCols + N')'
								+ isnull(N' include (' + IncludeCols + N')', N'')
								+ N' with (' + Options + N', '
								+ case
									when @NormalizedCompression is not null then N'data_compression = ' + lower(@NormalizedCompression)
									when @PlacementMode in ('MapByName', 'SourceFG') and PartitionSchemeName is not null then isnull(CompressionClause, N'data_compression = ' + isnull(P1CompDesc, N'none'))
									when @PlacementMode = 'OverridePS' and PartitionSchemeName is not null and (@TargetSchemeFanout is null or @TargetSchemeFanout = SourceFanout) then isnull(CompressionClause, N'data_compression = ' + isnull(P1CompDesc, N'none'))
									else N'data_compression = ' + isnull(P1CompDesc, N'none')
								  end
								+ N') on '
								+ case
									when @PlacementMode = 'OverridePS' then quotename(@OverridePSName) + N'(' + quotename(isnull(@CurPartCol, @OverridePartCol)) + N')'
									when @PlacementMode = 'OverrideFG' then quotename(@OverrideFGName)
									when @PlacementMode = 'DefaultFG' then quotename(@TargetDefaultFG)
									when PartitionSchemeName is not null then quotename(PartitionSchemeName) + N'(' + quotename(PartColName) + N')'
									when @PlacementMode = 'MapByName' and IsDefaultSourceFG = 1 then quotename(@TargetDefaultFG)
									else quotename(SourceFG)
								  end + N';',
								N'''', N''''''
							) + N''';'
			from #ViewIndexes
			where ViewObjectID = @CurViewID
			order by IndexID;

		insert into #Script (PartName, Definition)
			select	'Disable Indexed View Index',
					N'if exists (select 1 from sys.indexes where object_id = object_id(N''' + @CurQuotedEsc
					+ N''') and name = N''' + replace(IndexName, N'''', N'''''') + N''' and is_disabled = 0) '
					+ N'exec sys.sp_executesql N''' + @SetOptions
					+ replace(N'alter index ' + quotename(IndexName) + N' on ' + @CurQuoted + N' disable;', N'''', N'''''') + N''';'
			from #ViewIndexes
			where ViewObjectID = @CurViewID
				and IsDisabled = 1
			order by IndexID desc;

		fetch next from cViews into @CurViewID, @CurSchema, @CurViewName, @CurQuoted, @CurDef, @CurAnsi, @CurQuotedId, @CurPartCol;
	end;
	close cViews;
	deallocate cViews;

	if @PlanMode in (1, 2)
	begin
		select	@PlanJson = isnull((
										select	Ordinal, PartName, Definition
										from #Script
										order by Ordinal
										for json path
									), N'[]');
		if @PlanMode = 1
			select	Ordinal, PartName, Definition
			from #Script
			order by Ordinal;
		return;
	end;

	if not exists (select 1 from #Script)
		return;

	declare	@SQL nvarchar(max), @PartName varchar(40);
	declare cSteps cursor local static forward_only read_only for
		select	PartName, Definition
		from #Script
		order by Ordinal;
	open cSteps;
	fetch next from cSteps into @PartName, @SQL;
	while @@fetch_status = 0
	begin
		begin try
			exec @TargetExec @SQL;
		end try
		begin catch
			if @IsContinue = 1 and xact_state() <> -1
				print N'Warning [z.usp_CopyIndexedView - ' + @PartName + N']: ' + z.fn_GetFullErrorMessage();
			else
				throw;
		end catch;
		fetch next from cSteps into @PartName, @SQL;
	end;
	close cSteps;
	deallocate cSteps;
end
go
