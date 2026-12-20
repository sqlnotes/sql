/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/030-CopyMoveSwap/modules/1070%20Procedures/z.usp_MoveIndexedView.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/030-CopyMoveSwap/docs/move-indexed-view.md#zusp_moveindexedview

Moves or rebuilds an existing indexed view's unique clustered index and nonclustered indexes
to a target filegroup or partition scheme (and optionally changes data compression) using
CREATE ... INDEX ... WITH (DROP_EXISTING = ON), preserving index options, per-partition
compression, disabled nonclustered index states, view permissions, and extended properties.
*/
create or alter procedure z.usp_MoveIndexedView
(
	@ViewName nvarchar(max),
	@FileGroupOrPartitionScheme nvarchar(600) = null,
	@DataCompression varchar(20) = null,
	@Online bit = 0,
	@DatabaseName nvarchar(max) = null,
	@ShowPlan tinyint = 0,
	@PlanJson nvarchar(max) = null output
)
as
begin
	set nocount, xact_abort on;
	declare	@PlanMode tinyint = isnull(@ShowPlan, 0),
			@IsOnline bit = isnull(@Online, 0),
			@CleanViewName nvarchar(max) = nullif(trim(@ViewName), N''),
			@CleanPlacement nvarchar(600) = nullif(trim(@FileGroupOrPartitionScheme), N''),
			@NormalizedCompression varchar(20) = upper(nullif(trim(@DataCompression), ''));

	if @PlanMode not in (0, 1, 2)
		throw 50000, '@ShowPlan must be 0, 1, or 2.', 1;
	if @IsOnline = 1 and @PlanMode = 0 and (@@trancount > 0 or (@@options & 2) = 2)
		throw 50000, '@Online = 1 cannot be executed inside an active or implicit transaction.', 1;
	if @NormalizedCompression is not null and @NormalizedCompression not in ('NONE', 'ROW', 'PAGE')
		throw 50000, '@DataCompression must be NONE, ROW, or PAGE for indexed views.', 1;
	if @CleanViewName is null or parsename(@CleanViewName, 3) is not null or parsename(@CleanViewName, 4) is not null
		throw 50000, '@ViewName must identify an existing indexed view (one- or two-part name).', 1;

	declare	@TargetDatabase sysname = z.fn_ResolveDatabaseName(@DatabaseName);
	if @TargetDatabase is null
		throw 50000, '@DatabaseName must identify an existing online accessible database.', 1;

	declare	@DatabaseExecutor nvarchar(300) = quotename(@TargetDatabase) + N'.sys.sp_executesql',
			@PlacementMode varchar(20) = 'KeepCurrent',
			@OverrideFGName nvarchar(128) = null,
			@OverridePSName nvarchar(128) = null,
			@OverridePartCol nvarchar(128) = null,
			@TargetSchemeFanout int = null,
			@OpenParen int = 0,
			@CompKey nvarchar(600) = replace(isnull(@CleanPlacement, N''), N' ', N'');

	if @CleanPlacement is null
		select	@PlacementMode = 'KeepCurrent';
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
				throw 50000, '@FileGroupOrPartitionScheme must identify an existing writable filegroup or PartitionScheme(Column).', 1;
			select	@PlacementMode = 'OverridePS';
		end
		else
		begin
			select	@OverrideFGName = iif(left(@CleanPlacement, 1) = N'[' and right(@CleanPlacement, 1) = N']', parsename(@CleanPlacement, 1), @CleanPlacement),
					@PlacementMode = 'OverrideFG';
		end;
	end;

	create table #MoveIndexes(
								IndexID int not null primary key, IndexName nvarchar(128) not null, IndexType tinyint not null,
								IsUnique bit not null, IsDisabled bit not null, KeyCols nvarchar(max) not null,
								IncludeCols nvarchar(max), Options nvarchar(max) not null, IsStatsIncremental bit not null,
								SourceFG nvarchar(128), SourcePS nvarchar(128), SourcePartCol nvarchar(128),
								SourceFanout int, P1CompDesc nvarchar(20), CompressionClause nvarchar(max)
							);
	create table #Script (Ordinal int identity(1, 1) not null primary key, PartName varchar(40) not null, Definition nvarchar(max) not null);

	declare	@ViewObjectID int, @ViewSchema nvarchar(128), @ResolvedViewName nvarchar(128),
			@ResolvedFG nvarchar(128), @ResolvedPS nvarchar(128), @ResolvedPartCol nvarchar(128),
			@MetaError nvarchar(2048);

	declare	@MetaSQL nvarchar(max) = N'
declare	@CiDisabled bit, @PartColID int, @FGReadOnly bit;

select	@ViewObjectID = v.object_id,
		@ViewSchema = s.name,
		@ResolvedViewName = v.name,
		@CiDisabled = ci.is_disabled
from sys.views v
	inner join sys.schemas s on s.schema_id = v.schema_id
	inner join sys.indexes ci on ci.object_id = v.object_id and ci.index_id = 1 and ci.is_hypothetical = 0
where v.object_id = object_id(@CleanViewName, N''V'')
	and v.is_ms_shipped = 0
	and s.name not in (N''sys'', N''INFORMATION_SCHEMA'');

if @ViewObjectID is null
begin
	select	@MetaError = N''@ViewName must identify an existing non-system indexed view in the target database.'';
	return;
end;

if @CiDisabled = 1
begin
	select	@MetaError = N''Cannot move an indexed view whose unique clustered index is disabled.'';
	return;
end;

if @PlacementMode = ''DefaultFG''
begin
	select	@ResolvedFG = fg.name,
			@FGReadOnly = fg.is_read_only
	from sys.filegroups fg
	where fg.type = ''FG''
		and fg.is_default = 1;
	if @ResolvedFG is null or @FGReadOnly = 1
	begin
		select	@MetaError = N''The target database default filegroup is missing or read-only.'';
		return;
	end;
end
else if @PlacementMode = ''OverrideFG''
begin
	select	@ResolvedFG = fg.name,
			@FGReadOnly = fg.is_read_only
	from sys.filegroups fg
	where fg.type = ''FG''
		and (fg.name = @CleanPlacement or fg.name = @OverrideFGName);
	if @ResolvedFG is null
	begin
		select	@MetaError = N''@FileGroupOrPartitionScheme must identify an existing writable ROWS filegroup or PartitionScheme(Column).'';
		return;
	end;
	if @FGReadOnly = 1
	begin
		select	@MetaError = N''Target filegroup specified in @FileGroupOrPartitionScheme cannot be read-only.'';
		return;
	end;
end
else if @PlacementMode = ''OverridePS''
begin
	declare	@ResolvedPSID int;
	select	@ResolvedPSID = ps.data_space_id,
			@ResolvedPS = ps.name,
			@TargetSchemeFanout = pf.fanout
	from sys.partition_schemes ps
		inner join sys.partition_functions pf on pf.function_id = ps.function_id
	where ps.name = @OverridePSName;
	if @ResolvedPS is null
	begin
		select	@MetaError = N''@FileGroupOrPartitionScheme must identify an existing writable ROWS filegroup or PartitionScheme(Column).'';
		return;
	end;
	if exists (
				select	1
				from sys.destination_data_spaces d
					inner join sys.filegroups fg on fg.data_space_id = d.data_space_id
				where d.partition_scheme_id = @ResolvedPSID
					and (fg.type <> ''FG'' or fg.is_read_only = 1)
			)
	begin
		select	@MetaError = N''Target partition scheme specified in @FileGroupOrPartitionScheme references a read-only or non-ROWS filegroup.'';
		return;
	end;

	select	@PartColID = c.column_id,
			@ResolvedPartCol = c.name
	from sys.columns c
	where c.object_id = @ViewObjectID
		and c.name = @OverridePartCol;
	if @PartColID is null
	begin
		select	@MetaError = N''Partition column specified in @FileGroupOrPartitionScheme does not exist on the indexed view.'';
		return;
	end;

	if exists (
				select	1
				from sys.indexes i
				where i.object_id = @ViewObjectID
					and i.index_id > 0
					and i.type in (1, 2)
					and i.is_hypothetical = 0
					and i.is_unique = 1
					and not exists (
										select	1
										from sys.index_columns ic
										where ic.object_id = i.object_id
											and ic.index_id = i.index_id
											and ic.key_ordinal > 0
											and ic.column_id = @PartColID
									)
			)
	begin
		select	@MetaError = N''Partition column specified in @FileGroupOrPartitionScheme must be a key column of the unique clustered index and every unique nonclustered index on the view.'';
		return;
	end;
end;

;with PartComp as
(
	select	p.index_id, p.partition_number,
			lower(p.data_compression_desc) CompDesc,
			p.partition_number - row_number() over (partition by p.index_id, p.data_compression_desc order by p.partition_number) Grp
	from sys.partitions p
	where p.object_id = @ViewObjectID
		and p.index_id > 0
),
CompRanges as
(
	select	index_id, CompDesc, min(partition_number) MinPart, max(partition_number) MaxPart
	from PartComp
	group by index_id, CompDesc, Grp
),
CompByDesc as
(
	select	index_id, CompDesc,
			string_agg(cast(iif(MinPart = MaxPart, cast(MinPart as nvarchar(10)), cast(MinPart as nvarchar(10)) + N'' to '' + cast(MaxPart as nvarchar(10))) as nvarchar(max)), N'', '') within group (order by MinPart) RangeList,
			min(MinPart) FirstPart
	from CompRanges
	group by index_id, CompDesc
),
ViewPartComp as
(
	select	index_id,
			iif(count(*) = 1, N''data_compression = '' + max(CompDesc), string_agg(cast(N''data_compression = '' + CompDesc + N'' on partitions ('' + RangeList + N'')'' as nvarchar(max)), N'', '') within group (order by FirstPart)) CompressionClause
	from CompByDesc
	group by index_id
)
insert into #MoveIndexes(
							IndexID, IndexName, IndexType, IsUnique, IsDisabled, KeyCols, IncludeCols,
							Options, IsStatsIncremental, SourceFG, SourcePS, SourcePartCol, SourceFanout, P1CompDesc, CompressionClause
						)
	select	i.index_id, i.name, i.type, i.is_unique, i.is_disabled, k.KeyCols, inc.IncludeCols,
			N''pad_index = '' + iif(i.is_padded = 1, N''on'', N''off'')
			+ case when i.fill_factor > 0 then N'', fillfactor = '' + convert(nvarchar(3), i.fill_factor) else N'''' end
			+ N'', allow_row_locks = '' + iif(i.allow_row_locks = 1, N''on'', N''off'')
			+ N'', allow_page_locks = '' + iif(i.allow_page_locks = 1, N''on'', N''off'')
			+ N'', optimize_for_sequential_key = '' + iif(i.optimize_for_sequential_key = 1, N''on'', N''off'')
			+ iif(st.no_recompute = 1, N'', statistics_norecompute = on'', N'', statistics_norecompute = off''),
			isnull(st.is_incremental, 0),
			fg.name, ps.name, col_name(i.object_id, pc.column_id), pf.fanout,
			lower(p1.data_compression_desc), vpc.CompressionClause
	from sys.indexes i
		left join sys.stats st on st.object_id = i.object_id and st.stats_id = i.index_id
		left join sys.partitions p1 on p1.object_id = i.object_id and p1.index_id = i.index_id and p1.partition_number = 1
		left join ViewPartComp vpc on vpc.index_id = i.index_id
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
	where i.object_id = @ViewObjectID
		and i.index_id > 0
		and i.type in (1, 2)
		and i.is_hypothetical = 0
	order by i.index_id;';

	exec @DatabaseExecutor	@MetaSQL,
							N'@CleanViewName nvarchar(max), @PlacementMode varchar(20), @CleanPlacement nvarchar(600), @OverrideFGName nvarchar(128), @OverridePSName nvarchar(128), @OverridePartCol nvarchar(128), @ViewObjectID int output, @ViewSchema nvarchar(128) output, @ResolvedViewName nvarchar(128) output, @ResolvedFG nvarchar(128) output, @ResolvedPS nvarchar(128) output, @ResolvedPartCol nvarchar(128) output, @TargetSchemeFanout int output, @MetaError nvarchar(2048) output',
							@CleanViewName = @CleanViewName,
							@PlacementMode = @PlacementMode,
							@CleanPlacement = @CleanPlacement,
							@OverrideFGName = @OverrideFGName,
							@OverridePSName = @OverridePSName,
							@OverridePartCol = @OverridePartCol,
							@ViewObjectID = @ViewObjectID output,
							@ViewSchema = @ViewSchema output,
							@ResolvedViewName = @ResolvedViewName output,
							@ResolvedFG = @ResolvedFG output,
							@ResolvedPS = @ResolvedPS output,
							@ResolvedPartCol = @ResolvedPartCol output,
							@TargetSchemeFanout = @TargetSchemeFanout output,
							@MetaError = @MetaError output;

	if @MetaError is not null
		throw 50000, @MetaError, 1;

	declare	@QuotedView nvarchar(520) = quotename(@ViewSchema) + N'.' + quotename(@ResolvedViewName),
			@SetOptions nvarchar(300) = N'set ansi_nulls, quoted_identifier, ansi_padding, ansi_warnings, arithabort, concat_null_yields_null on; set numeric_roundabort off; ';

	declare	@IdxID int, @IdxName nvarchar(128), @IdxType tinyint, @IdxUnique bit, @IdxDisabled bit,
			@IdxKeys nvarchar(max), @IdxInc nvarchar(max), @IdxOpts nvarchar(max), @IdxStatsInc bit,
			@SrcFG nvarchar(128), @SrcPS nvarchar(128), @SrcPartCol nvarchar(128),
			@SrcFanout int, @P1Comp nvarchar(20), @CompClause nvarchar(max),
			@TargetPlacement nvarchar(600), @TargetIsPartitioned bit, @EffectiveComp nvarchar(max), @CreateSQL nvarchar(max);

	declare cIdx cursor local static forward_only read_only for
		select	IndexID, IndexName, IndexType, IsUnique, IsDisabled, KeyCols, IncludeCols,
				Options, IsStatsIncremental, SourceFG, SourcePS, SourcePartCol, SourceFanout, P1CompDesc, CompressionClause
		from #MoveIndexes
		order by IndexID;
	open cIdx;
	fetch next from cIdx into @IdxID, @IdxName, @IdxType, @IdxUnique, @IdxDisabled, @IdxKeys, @IdxInc, @IdxOpts, @IdxStatsInc, @SrcFG, @SrcPS, @SrcPartCol, @SrcFanout, @P1Comp, @CompClause;
	while @@fetch_status = 0
	begin
		select	@TargetIsPartitioned = case
											when @PlacementMode = 'OverridePS' then 1
											when @PlacementMode = 'KeepCurrent' and @SrcPS is not null then 1
											else 0
									   end,
				@TargetPlacement = case @PlacementMode
										when 'OverridePS' then quotename(@ResolvedPS) + N'(' + quotename(@ResolvedPartCol) + N')'
										when 'OverrideFG' then quotename(@ResolvedFG)
										when 'DefaultFG' then quotename(@ResolvedFG)
										else case
												when @SrcPS is not null then quotename(@SrcPS) + N'(' + quotename(@SrcPartCol) + N')'
												else quotename(@SrcFG)
											 end
									end,
				@EffectiveComp = case
									when @NormalizedCompression is not null then N'data_compression = ' + lower(@NormalizedCompression)
									when @PlacementMode = 'KeepCurrent' and @SrcPS is not null then isnull(@CompClause, N'data_compression = ' + isnull(@P1Comp, N'none'))
									when @PlacementMode = 'OverridePS' and @SrcPS is not null and @TargetSchemeFanout = @SrcFanout then isnull(@CompClause, N'data_compression = ' + isnull(@P1Comp, N'none'))
									else N'data_compression = ' + isnull(@P1Comp, N'none')
								 end;

		select	@CreateSQL = N'create ' + iif(@IdxUnique = 1, N'unique ', N'')
							+ iif(@IdxType = 1, N'clustered', N'nonclustered')
							+ N' index ' + quotename(@IdxName)
							+ N' on ' + @QuotedView
							+ N' (' + @IdxKeys + N')'
							+ isnull(N' include (' + @IdxInc + N')', N'')
							+ N' with (drop_existing = on, ' + @IdxOpts
							+ iif(@TargetIsPartitioned = 1 and @IdxStatsInc = 1, N', statistics_incremental = on', N'')
							+ iif(@IsOnline = 1 and @IdxDisabled = 0, N', online = on', N'')
							+ N', ' + @EffectiveComp + N') on ' + @TargetPlacement + N';';

		insert into #Script (PartName, Definition)
			values(
					iif(@IdxID = 1, 'Move Clustered Index', 'Move Nonclustered Index'),
					N'exec sys.sp_executesql N''' + @SetOptions + N'exec(@Def);'', N''@Def nvarchar(max)'', @Def = N''' + replace(@CreateSQL, N'''', N'''''') + N''';'
				);

		if @IdxID > 1 and @IdxDisabled = 1
			insert into #Script (PartName, Definition)
				values(
						'Disable Nonclustered Index',
						N'exec sys.sp_executesql N''' + @SetOptions + replace(N'alter index ' + quotename(@IdxName) + N' on ' + @QuotedView + N' disable;', N'''', N'''''') + N''';'
					);

		fetch next from cIdx into @IdxID, @IdxName, @IdxType, @IdxUnique, @IdxDisabled, @IdxKeys, @IdxInc, @IdxOpts, @IdxStatsInc, @SrcFG, @SrcPS, @SrcPartCol, @SrcFanout, @P1Comp, @CompClause;
	end;
	close cIdx;
	deallocate cIdx;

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

	declare	@SQL nvarchar(max);
	declare cSteps cursor local static forward_only read_only for
		select	Definition
		from #Script
		order by Ordinal;
	open cSteps;
	fetch next from cSteps into @SQL;
	while @@fetch_status = 0
	begin
		exec @DatabaseExecutor @SQL;
		fetch next from cSteps into @SQL;
	end;
	close cSteps;
	deallocate cSteps;
end
go
