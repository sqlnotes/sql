/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/010-Partition/modules/1070%20Procedures/z.usp_CopyPartitionFunction.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/010-Partition/docs/reference/copy.md#zusp_copypartitionfunction

Scripts or copies partition functions (preserving RANGE LEFT/RIGHT, parameter data type,
and typed boundary values via z.fn_FormatSqlVariantLiteral) from a source database to a
target database using idempotent existence checks.
*/
create or alter procedure z.usp_CopyPartitionFunction
(
	@SourceDatabaseName nvarchar(max) = null,
	@TargetDatabaseName nvarchar(max) = null,
	@FunctionName nvarchar(258) = null,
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
			@CleanFunc nvarchar(258) = nullif(trim(@FunctionName), N'');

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

	if @ExcludeSchemaZ is null and @CleanFunc is null
	begin
		if db_id(@SourceDatabase) = db_id()
			select	@HasSchemaZ = 1;
		else
			exec @SourceExec	N'select @HasSchemaZ = iif(object_id(N''z.Systems'', N''U'') is not null, 1, 0);',
								N'@HasSchemaZ bit output',
								@HasSchemaZ = @HasSchemaZ output;
	end;
	declare	@SkipSchemaZ bit = isnull(@ExcludeSchemaZ, @HasSchemaZ);

	create table #PFs(
						FunctionID int not null primary key, FunctionName nvarchar(128) not null,
						TypeSpec nvarchar(300) not null, RangeSide varchar(5) not null
					);
	create table #PFVals (FunctionID int not null, BoundaryID int not null, BoundaryValue sql_variant, primary key (FunctionID, BoundaryID));
	create table #Script (Ordinal int identity(1, 1) not null primary key, PartName varchar(40) not null, Definition nvarchar(max) not null);

	declare	@MetaSQL nvarchar(max) = N'
declare	@UnquotedFunc nvarchar(128) = iif(left(@CleanFunc, 1) = N''['' and right(@CleanFunc, 1) = N'']'', parsename(@CleanFunc, 1), null);

insert into #PFs (FunctionID, FunctionName, TypeSpec, RangeSide)
	select	pf.function_id,
			pf.name,
			case
				when t.is_user_defined = 1 then quotename(schema_name(t.schema_id)) + N''.'' + quotename(t.name)
				else t.name
					+ case
						when t.name in (N''varchar'', N''char'', N''varbinary'', N''binary'') then N''('' + convert(nvarchar(10), pp.max_length) + N'')''
						when t.name in (N''nvarchar'', N''nchar'') then N''('' + convert(nvarchar(10), pp.max_length / 2) + N'')''
						when t.name in (N''decimal'', N''numeric'') then N''('' + convert(nvarchar(10), pp.precision) + N'','' + convert(nvarchar(10), pp.scale) + N'')''
						when t.name in (N''datetime2'', N''datetimeoffset'', N''time'') then N''('' + convert(nvarchar(10), pp.scale) + N'')''
						when t.name = N''float'' then N''('' + convert(nvarchar(10), pp.precision) + N'')''
						else N''''
					  end
			end,
			iif(pf.boundary_value_on_right = 1, ''right'', ''left'')
	from sys.partition_functions pf
		inner join sys.partition_parameters pp on pp.function_id = pf.function_id and pp.parameter_id = 1
		inner join sys.types t on t.user_type_id = pp.user_type_id
	where (
				@CleanFunc is null
				or pf.name = isnull(@UnquotedFunc, @CleanFunc)
			)
		and not (
					@SkipSchemaZ = 1
					and pf.name like N''PF[_]SchemaZ%''
					and not exists (
										select	1
										from sys.partition_schemes ps
											inner join sys.indexes i on i.data_space_id = ps.data_space_id
											inner join sys.objects o on o.object_id = i.object_id
										where ps.function_id = pf.function_id
											and o.is_ms_shipped = 0
											and schema_name(o.schema_id) not in (N''z'', N''sys'', N''INFORMATION_SCHEMA'')
									)
				)
	order by pf.name;

insert into #PFVals (FunctionID, BoundaryID, BoundaryValue)
	select	prv.function_id, prv.boundary_id, prv.value
	from sys.partition_range_values prv
		inner join #PFs pf on pf.FunctionID = prv.function_id
	where prv.parameter_id = 1;';

	exec @SourceExec	@MetaSQL,
						N'@CleanFunc nvarchar(258), @SkipSchemaZ bit',
						@CleanFunc = @CleanFunc,
						@SkipSchemaZ = @SkipSchemaZ;

	;with ValLists as
	(
		select	FunctionID,
				string_agg(cast(z.fn_FormatSqlVariantLiteral(BoundaryValue) as nvarchar(max)), N', ') within group (order by BoundaryID) ValuesSQL
		from #PFVals
		group by FunctionID
	)
	insert into #Script (PartName, Definition)
		select	'Partition Function',
				N'if not exists (select 1 from sys.partition_functions where name = N''' + replace(pf.FunctionName, N'''', N'''''')
				+ N''') create partition function ' + quotename(pf.FunctionName) + N' (' + pf.TypeSpec + N') as range '
				+ pf.RangeSide + N' for values (' + isnull(v.ValuesSQL, N'') + N');'
		from #PFs pf
			left join ValLists v on v.FunctionID = pf.FunctionID
		order by pf.FunctionName;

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
				print N'Warning [z.usp_CopyPartitionFunction - ' + @PartName + N']: ' + z.fn_GetFullErrorMessage();
			else
				throw;
		end catch;
		fetch next from cSteps into @PartName, @SQL;
	end;
	close cSteps;
	deallocate cSteps;
end
go
