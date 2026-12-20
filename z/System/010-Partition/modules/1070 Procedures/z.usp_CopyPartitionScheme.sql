/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/010-Partition/modules/1070%20Procedures/z.usp_CopyPartitionScheme.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/010-Partition/docs/reference/copy.md#zusp_copypartitionscheme

Scripts or copies single- and multi-filegroup partition schemes (preserving all active
partitions and NEXT USED slots, mapping source DEFAULT to target DEFAULT and non-default
filegroups by exact name) from a source database to a target database using idempotent
existence checks.
*/
create or alter procedure z.usp_CopyPartitionScheme
(
	@SourceDatabaseName nvarchar(max) = null,
	@TargetDatabaseName nvarchar(max) = null,
	@SchemeName nvarchar(258) = null,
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
			@CleanScheme nvarchar(258) = nullif(trim(@SchemeName), N'');

	if @PlanMode not in (0, 1, 2)
		throw 50000, '@ShowPlan must be 0, 1, or 2.', 1;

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

	if @ExcludeSchemaZ is null and @CleanScheme is null
	begin
		if db_id(@SourceDatabase) = db_id()
			select	@HasSchemaZ = 1;
		else
			exec @SourceExec	N'select @HasSchemaZ = iif(object_id(N''z.Systems'', N''U'') is not null, 1, 0);',
								N'@HasSchemaZ bit output',
								@HasSchemaZ = @HasSchemaZ output;
	end;
	declare	@SkipSchemaZ bit = isnull(@ExcludeSchemaZ, @HasSchemaZ);

	create table #PS (DataSpaceID int not null primary key, SchemeName nvarchar(128) not null, FunctionName nvarchar(128) not null);
	create table #PSDest (DataSpaceID int not null, DestID int not null, SourceFG nvarchar(128) collate Latin1_General_100_BIN2 not null, IsDefaultFG bit not null, TargetFG nvarchar(128) null, primary key (DataSpaceID, DestID));
	create table #SkippedPS (SchemeName nvarchar(128) not null);
	create table #Script (Ordinal int identity(1, 1) not null primary key, PartName varchar(40) not null, Definition nvarchar(max) not null);

	declare	@SourceDefaultFG nvarchar(128), @TargetDefaultFG nvarchar(128);
	declare	@MetaSQL nvarchar(max) = N'
declare	@UnquotedScheme nvarchar(128) = iif(left(@CleanScheme, 1) = N''['' and right(@CleanScheme, 1) = N'']'', parsename(@CleanScheme, 1), null);
select	@SourceDefaultFG = name from sys.filegroups where is_default = 1 and type = ''FG'';

insert into #SkippedPS (SchemeName)
	select	ps.name
	from sys.partition_schemes ps
	where (
				@CleanScheme is null
				or ps.name = isnull(@UnquotedScheme, @CleanScheme)
			)
		and exists (
						select	1
						from sys.destination_data_spaces d
							inner join sys.filegroups fg on fg.data_space_id = d.data_space_id
						where d.partition_scheme_id = ps.data_space_id
							and fg.type <> ''FG''
					)
	order by ps.name;

insert into #PS (DataSpaceID, SchemeName, FunctionName)
	select	ps.data_space_id, ps.name, pf.name
	from sys.partition_schemes ps
		inner join sys.partition_functions pf on pf.function_id = ps.function_id
	where (
				@CleanScheme is null
				or ps.name = isnull(@UnquotedScheme, @CleanScheme)
			)
		and not exists (
							select	1
							from sys.destination_data_spaces d
								inner join sys.filegroups fg on fg.data_space_id = d.data_space_id
							where d.partition_scheme_id = ps.data_space_id
								and fg.type <> ''FG''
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
	order by ps.name;

insert into #PSDest (DataSpaceID, DestID, SourceFG, IsDefaultFG)
	select	d.partition_scheme_id, d.destination_id, fg.name, fg.is_default
	from sys.destination_data_spaces d
		inner join #PS ps on ps.DataSpaceID = d.partition_scheme_id
		inner join sys.filegroups fg on fg.data_space_id = d.data_space_id
	where fg.type = ''FG''
	order by d.partition_scheme_id, d.destination_id;';

	exec @SourceExec	@MetaSQL,
						N'@CleanScheme nvarchar(258), @SkipSchemaZ bit, @SourceDefaultFG nvarchar(128) output',
						@CleanScheme = @CleanScheme,
						@SkipSchemaZ = @SkipSchemaZ,
						@SourceDefaultFG = @SourceDefaultFG output;

	if exists (select 1 from #SkippedPS)
	begin
		declare	@SkipPSMsg nvarchar(max);
		declare cSkipPS cursor local static forward_only read_only for
			select	N'Skipping non-ROWS partition scheme ' + quotename(SchemeName) + N' (FILESTREAM/memory-optimized partition schemes are not supported).'
			from #SkippedPS
			order by SchemeName;
		open cSkipPS;
		fetch next from cSkipPS into @SkipPSMsg;
		while @@fetch_status = 0
		begin
			print @SkipPSMsg;
			fetch next from cSkipPS into @SkipPSMsg;
		end;
		close cSkipPS;
		deallocate cSkipPS;
	end;

	if @TargetDatabase is not null
	begin
		create table #NeededFGs (FGName nvarchar(128) collate Latin1_General_100_BIN2 not null primary key, TargetFGName nvarchar(128) null, IsReadOnly bit null);
		insert into #NeededFGs (FGName)
			select distinct SourceFG
			from #PSDest
			where IsDefaultFG = 0;

		exec @TargetExec	N'
select	@TargetDefaultFG = name from sys.filegroups where type = ''FG'' and is_default = 1;
update n
	set TargetFGName = fg.name,
		IsReadOnly = fg.is_read_only
from #NeededFGs n
	inner join sys.filegroups fg on fg.type = ''FG'' and fg.name = n.FGName collate database_default;',
							N'@TargetDefaultFG nvarchar(128) output',
							@TargetDefaultFG = @TargetDefaultFG output;

		declare	@InvalidFGs nvarchar(max);
		select	@InvalidFGs = string_agg(cast(quotename(FGName) + iif(TargetFGName is null, N' (missing)', N' (read-only)') as nvarchar(max)), N', ') within group (order by FGName)
		from #NeededFGs
		where TargetFGName is null or IsReadOnly = 1;

		if @InvalidFGs is not null
		begin
			declare	@ErrMsg nvarchar(2048) = N'Target database is missing or has read-only filegroup(s) required by partition scheme(s): ' + @InvalidFGs + N'.';
			throw 50000, @ErrMsg, 1;
		end;

		update d
			set TargetFG = n.TargetFGName
		from #PSDest d
			inner join #NeededFGs n on n.FGName = d.SourceFG
		where d.IsDefaultFG = 0;
	end
	else
		select	@TargetDefaultFG = @SourceDefaultFG;

	;with FGLists as
	(
		select	DataSpaceID,
				string_agg(cast(quotename(iif(IsDefaultFG = 1, @TargetDefaultFG, isnull(TargetFG, SourceFG))) as nvarchar(max)), N', ') within group (order by DestID) FGList
		from #PSDest
		group by DataSpaceID
	)
	insert into #Script (PartName, Definition)
		select	'Partition Scheme',
				N'if not exists (select 1 from sys.partition_schemes where name = N''' + replace(ps.SchemeName, N'''', N'''''')
				+ N''') create partition scheme ' + quotename(ps.SchemeName)
				+ N' as partition ' + quotename(ps.FunctionName)
				+ N' to (' + l.FGList + N');'
		from #PS ps
			inner join FGLists l on l.DataSpaceID = ps.DataSpaceID
		order by ps.SchemeName;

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
				print N'Warning [z.usp_CopyPartitionScheme - ' + @PartName + N']: ' + z.fn_GetFullErrorMessage();
			else
				throw;
		end catch;
		fetch next from cSteps into @PartName, @SQL;
	end;
	close cSteps;
	deallocate cSteps;
end
go
