/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/modules/1070%20Procedures/z.usp_CopyExtendedProperty.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/docs/reference/schema-copy.md#cross-database-metadata-copy-primitives

Scripts or copies non-system extended properties from a source database to a target
database using z.fn_FormatSqlVariantLiteral and idempotent fn_listextendedproperty checks,
excluding Service Broker objects by default.
*/
create or alter procedure z.usp_CopyExtendedProperty
(
	@SourceDatabaseName nvarchar(max) = null,
	@TargetDatabaseName nvarchar(max) = null,
	@ExcludeServiceBroker bit = 1,
	@ExcludeDatabaseDdlTriggers bit = 0,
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
			@SkipSB bit = isnull(@ExcludeServiceBroker, 1),
			@SkipDdlTriggers bit = isnull(@ExcludeDatabaseDdlTriggers, 0);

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

	create table #Props(
							Ordinal int identity(1, 1) not null primary key, PropName nvarchar(128) not null, PropValue sql_variant,
							Level0Type nvarchar(128), Level0Name nvarchar(128), Level1Type nvarchar(128),
							Level1Name nvarchar(128), Level2Type nvarchar(128), Level2Name nvarchar(128)
						);
	create table #Script (Ordinal int identity(1, 1) not null primary key, PartName varchar(40) not null, Definition nvarchar(max) not null);

	declare	@MetaSQL nvarchar(max) = N'
;with RawProps as
(
	-- 0: DATABASE
	select	ep.name PropName, ep.value PropValue,
			cast(null as nvarchar(128)) L0T, cast(null as nvarchar(128)) L0N,
			cast(null as nvarchar(128)) L1T, cast(null as nvarchar(128)) L1N,
			cast(null as nvarchar(128)) L2T, cast(null as nvarchar(128)) L2N
	from sys.extended_properties ep
	where ep.class_desc = N''DATABASE''
		and ep.name <> N''microsoft_database_tools_support''

	union all
	-- 1a: Top-level OBJECT_OR_COLUMN (minor_id = 0, parent_object_id = 0)
	select	ep.name, ep.value,
			N''SCHEMA'', s.name,
			case rtrim(o.type)
				when ''U'' then N''TABLE''
				when ''V'' then N''VIEW''
				when ''P'' then N''PROCEDURE''
				when ''FN'' then N''FUNCTION''
				when ''IF'' then N''FUNCTION''
				when ''TF'' then N''FUNCTION''
				when ''SN'' then N''SYNONYM''
				when ''SO'' then N''SEQUENCE''
				when ''SQ'' then N''QUEUE''
			end,
			o.name,
			null, null
	from sys.extended_properties ep
		inner join sys.objects o on o.object_id = ep.major_id
		inner join sys.schemas s on s.schema_id = o.schema_id
	where ep.class_desc = N''OBJECT_OR_COLUMN''
		and ep.minor_id = 0
		and o.parent_object_id = 0
		and o.is_ms_shipped = 0
		and s.name not in (N''sys'', N''INFORMATION_SCHEMA'')
		and (@SkipSchemaZ = 0 or s.name <> N''z'')
		and (@SkipCdc = 0 or s.name <> N''cdc'')
		and (@SkipSB = 0 or o.type <> ''SQ'')

	union all
	-- 1b: Child OBJECT_OR_COLUMN (minor_id = 0, parent_object_id > 0: triggers, constraints)
	select	ep.name, ep.value,
			N''SCHEMA'', ps.name,
			case rtrim(po.type) when ''V'' then N''VIEW'' else N''TABLE'' end, po.name,
			case rtrim(o.type) when ''TR'' then N''TRIGGER'' else N''CONSTRAINT'' end, o.name
	from sys.extended_properties ep
		inner join sys.objects o on o.object_id = ep.major_id
		inner join sys.objects po on po.object_id = o.parent_object_id
		inner join sys.schemas ps on ps.schema_id = po.schema_id
	where ep.class_desc = N''OBJECT_OR_COLUMN''
		and ep.minor_id = 0
		and o.parent_object_id > 0
		and o.is_ms_shipped = 0
		and po.is_ms_shipped = 0
		and o.type in (''TR'', ''PK'', ''UQ'', ''F'', ''C'', ''D'')
		and ps.name not in (N''sys'', N''INFORMATION_SCHEMA'')
		and (@SkipSchemaZ = 0 or ps.name <> N''z'')
		and (@SkipCdc = 0 or ps.name <> N''cdc'')

	union all
	-- 1c: COLUMN (minor_id > 0)
	select	ep.name, ep.value,
			N''SCHEMA'', s.name,
			case rtrim(o.type)
				when ''U'' then N''TABLE''
				when ''V'' then N''VIEW''
				when ''IF'' then N''FUNCTION''
				when ''TF'' then N''FUNCTION''
			end,
			o.name,
			N''COLUMN'', c.name
	from sys.extended_properties ep
		inner join sys.objects o on o.object_id = ep.major_id
		inner join sys.schemas s on s.schema_id = o.schema_id
		inner join sys.columns c on c.object_id = ep.major_id and c.column_id = ep.minor_id
	where ep.class_desc = N''OBJECT_OR_COLUMN''
		and ep.minor_id > 0
		and o.is_ms_shipped = 0
		and s.name not in (N''sys'', N''INFORMATION_SCHEMA'')
		and (@SkipSchemaZ = 0 or s.name <> N''z'')
		and (@SkipCdc = 0 or s.name <> N''cdc'')

	union all
	-- 2: PARAMETER
	select	ep.name, ep.value,
			N''SCHEMA'', s.name,
			case rtrim(o.type) when ''P'' then N''PROCEDURE'' else N''FUNCTION'' end, o.name,
			N''PARAMETER'', p.name
	from sys.extended_properties ep
		inner join sys.objects o on o.object_id = ep.major_id
		inner join sys.schemas s on s.schema_id = o.schema_id
		inner join sys.parameters p on p.object_id = ep.major_id and p.parameter_id = ep.minor_id
	where ep.class_desc = N''PARAMETER''
		and o.is_ms_shipped = 0
		and o.type in (''P'', ''FN'', ''IF'', ''TF'')
		and s.name not in (N''sys'', N''INFORMATION_SCHEMA'')
		and (@SkipSchemaZ = 0 or s.name <> N''z'')
		and (@SkipCdc = 0 or s.name <> N''cdc'')

	union all
	-- 3: SCHEMA
	select	ep.name, ep.value,
			N''SCHEMA'', s.name,
			null, null, null, null
	from sys.extended_properties ep
		inner join sys.schemas s on s.schema_id = ep.major_id
	where ep.class_desc = N''SCHEMA''
		and (s.schema_id = 1 or (s.schema_id > 4 and s.schema_id < 16384))
		and (@SkipSchemaZ = 0 or s.name <> N''z'')
		and (@SkipCdc = 0 or s.name <> N''cdc'')

	union all
	-- 4: DATABASE_PRINCIPAL (sp_addextendedproperty uses @level0type = N''USER'' for all principals)
	select	ep.name, ep.value,
			N''USER'', dp.name,
			null, null, null, null
	from sys.extended_properties ep
		inner join sys.database_principals dp on dp.principal_id = ep.major_id
	where ep.class_desc = N''DATABASE_PRINCIPAL''
		and dp.principal_id > 4
		and dp.is_fixed_role = 0
		and (@SkipCdc = 0 or dp.name <> N''cdc'')

	union all
	-- 6: TYPE
	select	ep.name, ep.value,
			N''SCHEMA'', s.name,
			N''TYPE'', t.name,
			null, null
	from sys.extended_properties ep
		inner join sys.types t on t.user_type_id = ep.major_id
		inner join sys.schemas s on s.schema_id = t.schema_id
	where ep.class_desc = N''TYPE''
		and t.is_user_defined = 1
		and (@SkipSchemaZ = 0 or s.name <> N''z'')
		and (@SkipCdc = 0 or s.name <> N''cdc'')

	union all
	-- 7: INDEX
	select	ep.name, ep.value,
			N''SCHEMA'', s.name,
			case rtrim(o.type) when ''V'' then N''VIEW'' else N''TABLE'' end, o.name,
			N''INDEX'', i.name
	from sys.extended_properties ep
		inner join sys.objects o on o.object_id = ep.major_id
		inner join sys.schemas s on s.schema_id = o.schema_id
		inner join sys.indexes i on i.object_id = ep.major_id and i.index_id = ep.minor_id
	where ep.class_desc = N''INDEX''
		and o.is_ms_shipped = 0
		and i.name is not null
		and s.name not in (N''sys'', N''INFORMATION_SCHEMA'')
		and (@SkipSchemaZ = 0 or s.name <> N''z'')
		and (@SkipCdc = 0 or s.name <> N''cdc'')

	union all
	-- 8: TYPE_COLUMN (user-defined table type columns: major_id = user_type_id, minor_id = column_id)
	select	ep.name, ep.value,
			N''SCHEMA'', s.name,
			N''TYPE'', tt.name,
			N''COLUMN'', c.name
	from sys.extended_properties ep
		inner join sys.table_types tt on tt.user_type_id = ep.major_id
		inner join sys.schemas s on s.schema_id = tt.schema_id
		inner join sys.columns c on c.object_id = tt.type_table_object_id and c.column_id = ep.minor_id
	where ep.class_desc = N''TYPE_COLUMN''
		and tt.is_user_defined = 1
		and s.name not in (N''sys'', N''INFORMATION_SCHEMA'')
		and (@SkipSchemaZ = 0 or s.name <> N''z'')
		and (@SkipCdc = 0 or s.name <> N''cdc'')

	union all
	-- 10: XML_SCHEMA_COLLECTION
	select	ep.name, ep.value,
			N''SCHEMA'', s.name,
			N''XML SCHEMA COLLECTION'', x.name,
			null, null
	from sys.extended_properties ep
		inner join sys.xml_schema_collections x on x.xml_collection_id = ep.major_id
		inner join sys.schemas s on s.schema_id = x.schema_id
	where ep.class_desc = N''XML_SCHEMA_COLLECTION''
		and x.xml_collection_id > 1
		and (@SkipSchemaZ = 0 or s.name <> N''z'')
		and (@SkipCdc = 0 or s.name <> N''cdc'')

	union all
	-- 20: DATASPACE (Partition Scheme / Filegroup)
	select	ep.name, ep.value,
			case when ps.data_space_id is not null then N''PARTITION SCHEME'' else N''FILEGROUP'' end,
			isnull(ps.name, fg.name),
			null, null, null, null
	from sys.extended_properties ep
		left join sys.partition_schemes ps on ps.data_space_id = ep.major_id
		left join sys.filegroups fg on fg.data_space_id = ep.major_id
	where ep.class_desc = N''DATASPACE''
		and (ps.data_space_id is not null or fg.data_space_id is not null)
		and (@SkipSchemaZ = 0 or isnull(ps.name, N'''') not like N''PS[_]SchemaZ%'')

	union all
	-- 21: PARTITION_FUNCTION
	select	ep.name, ep.value,
			N''PARTITION FUNCTION'', pf.name,
			null, null, null, null
	from sys.extended_properties ep
		inner join sys.partition_functions pf on pf.function_id = ep.major_id
	where ep.class_desc = N''PARTITION_FUNCTION''
		and (@SkipSchemaZ = 0 or pf.name not like N''PF[_]SchemaZ%'')

	union all
	-- DATABASE DDL TRIGGER
	select	ep.name, ep.value,
			N''TRIGGER'', tr.name,
			null, null, null, null
	from sys.extended_properties ep
		inner join sys.triggers tr on tr.object_id = ep.major_id and tr.parent_class = 0
	where @SkipDdlTriggers = 0
		and ep.class_desc = N''OBJECT_OR_COLUMN''
		and ep.minor_id = 0
		and tr.is_ms_shipped = 0
)
insert into #Props (PropName, PropValue, Level0Type, Level0Name, Level1Type, Level1Name, Level2Type, Level2Name)
	select	PropName, PropValue, L0T, L0N, L1T, L1N, L2T, L2N
	from RawProps
	where (L0T is null and L0N is null and L1T is null and L1N is null and L2T is null and L2N is null)
		or (
			L0T is not null and L0N is not null
			and (
				(L1T is null and L1N is null and L2T is null and L2N is null)
				or (
					L1T is not null and L1N is not null
					and (
						(L2T is null and L2N is null)
						or (L2T is not null and L2N is not null)
					)
				)
			)
		)
	order by isnull(L0T, N''''), isnull(L0N, N''''), isnull(L1T, N''''), isnull(L1N, N''''), isnull(L2T, N''''), isnull(L2N, N''''), PropName;';

	exec @SourceExec	@MetaSQL,
						N'@SkipSB bit, @SkipDdlTriggers bit, @SkipSchemaZ bit, @SkipCdc bit',
						@SkipSB = @SkipSB,
						@SkipDdlTriggers = @SkipDdlTriggers,
						@SkipSchemaZ = @SkipSchemaZ,
						@SkipCdc = @SkipCdc;

	insert into #Script (PartName, Definition)
		select	'Extended Property',
				N'if not exists (select 1 from sys.fn_listextendedproperty(N''' + replace(PropName, N'''', N'''''') + N''', '
				+ isnull(N'N''' + replace(Level0Type, N'''', N'''''') + N'''', N'null') + N', '
				+ isnull(N'N''' + replace(Level0Name, N'''', N'''''') + N'''', N'null') + N', '
				+ isnull(N'N''' + replace(Level1Type, N'''', N'''''') + N'''', N'null') + N', '
				+ isnull(N'N''' + replace(Level1Name, N'''', N'''''') + N'''', N'null') + N', '
				+ isnull(N'N''' + replace(Level2Type, N'''', N'''''') + N'''', N'null') + N', '
				+ isnull(N'N''' + replace(Level2Name, N'''', N'''''') + N'''', N'null')
				+ N')) begin declare @v sql_variant = ' + z.fn_FormatSqlVariantLiteral(PropValue)
				+ N'; exec sys.sp_addextendedproperty @name = N''' + replace(PropName, N'''', N'''''') + N''', @value = @v'
				+ case when Level0Type is not null then N', @level0type = N''' + replace(Level0Type, N'''', N'''''') + N''', @level0name = N''' + replace(Level0Name, N'''', N'''''') + N'''' else N'' end
				+ case when Level1Type is not null then N', @level1type = N''' + replace(Level1Type, N'''', N'''''') + N''', @level1name = N''' + replace(Level1Name, N'''', N'''''') + N'''' else N'' end
				+ case when Level2Type is not null then N', @level2type = N''' + replace(Level2Type, N'''', N'''''') + N''', @level2name = N''' + replace(Level2Name, N'''', N'''''') + N'''' else N'' end
				+ N'; end;'
		from #Props
		order by Ordinal;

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
				print N'Warning [z.usp_CopyExtendedProperty - ' + @PartName + N']: ' + z.fn_GetFullErrorMessage();
			else
				throw;
		end catch;
		fetch next from cSteps into @PartName, @SQL;
	end;
	close cSteps;
	deallocate cSteps;
end
go
