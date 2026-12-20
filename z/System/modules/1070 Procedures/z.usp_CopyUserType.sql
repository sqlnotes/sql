/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/modules/1070%20Procedures/z.usp_CopyUserType.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/docs/reference/schema-copy.md#cross-database-metadata-copy-primitives

Scripts or copies user-defined alias data types and user-defined table types (including
columns, defaults, primary keys, unique constraints, inline indexes, and check constraints)
from a source database to a target database using idempotent existence checks.
*/
create or alter procedure z.usp_CopyUserType
(
	@SourceDatabaseName nvarchar(max) = null,
	@TargetDatabaseName nvarchar(max) = null,
	@SchemaName nvarchar(258) = null,
	@TypeName nvarchar(258) = null,
	@IncludeAliasTypes bit = 1,
	@IncludeTableTypes bit = 1,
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
			@DoAlias bit = isnull(@IncludeAliasTypes, 1),
			@DoTable bit = isnull(@IncludeTableTypes, 1),
			@CleanSchema nvarchar(258) = nullif(trim(@SchemaName), N''),
			@CleanType nvarchar(258) = nullif(trim(@TypeName), N'');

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

	create table #RawTypes (PartName varchar(40) not null, SchemaName nvarchar(128) not null, TypeName nvarchar(128) not null, CreateStmt nvarchar(max) not null);
	create table #Script (Ordinal int identity(1, 1) not null primary key, PartName varchar(40) not null, Definition nvarchar(max) not null);
	create table #SkippedTypes (SchemaName nvarchar(128) not null, TypeName nvarchar(128) not null, Reason nvarchar(200) not null);

	declare	@MetaSQL nvarchar(max) = N'
declare	@UnquotedSchema nvarchar(128) = iif(left(@CleanSchema, 1) = N''['' and right(@CleanSchema, 1) = N'']'', parsename(@CleanSchema, 1), null),
		@UnquotedType nvarchar(128) = iif(left(@CleanType, 1) = N''['' and right(@CleanType, 1) = N'']'', parsename(@CleanType, 1), null);

if @DoAlias = 1
	insert into #SkippedTypes (SchemaName, TypeName, Reason)
		select	s.name, t.name, N''CLR assembly user-defined type is not supported''
		from sys.types t
			inner join sys.schemas s on s.schema_id = t.schema_id
		where t.is_user_defined = 1
			and t.is_assembly_type = 1
			and (@SkipSchemaZ = 0 or s.name <> N''z'')
			and (@CleanSchema is null or s.name = isnull(@UnquotedSchema, @CleanSchema))
			and (@CleanType is null or t.name = isnull(@UnquotedType, @CleanType))
		order by s.name, t.name;

if @DoAlias = 1
	insert into #RawTypes (PartName, SchemaName, TypeName, CreateStmt)
		select	''Alias Type'',
				s.name, t.name,
				N''create type '' + quotename(s.name) + N''.'' + quotename(t.name) + N'' from ''
				+ st.name
				+ case
					when st.name in (N''varchar'', N''char'', N''varbinary'', N''binary'') then N''('' + iif(t.max_length = -1, N''max'', convert(nvarchar(10), t.max_length)) + N'')''
					when st.name in (N''nvarchar'', N''nchar'') then N''('' + iif(t.max_length = -1, N''max'', convert(nvarchar(10), t.max_length / 2)) + N'')''
					when st.name in (N''decimal'', N''numeric'') then N''('' + convert(nvarchar(10), t.precision) + N'','' + convert(nvarchar(10), t.scale) + N'')''
					when st.name in (N''datetime2'', N''datetimeoffset'', N''time'') then N''('' + convert(nvarchar(10), t.scale) + N'')''
					when st.name = N''float'' then N''('' + convert(nvarchar(10), t.precision) + N'')''
					else N''''
				  end
				+ iif(t.is_nullable = 1, N'' null'', N'' not null'') + N'';''
		from sys.types t
			inner join sys.schemas s on s.schema_id = t.schema_id
			inner join sys.types st on st.user_type_id = t.system_type_id and st.is_user_defined = 0
		where t.is_user_defined = 1
			and t.is_table_type = 0
			and t.is_assembly_type = 0
			and (@SkipSchemaZ = 0 or s.name <> N''z'')
			and (@CleanSchema is null or s.name = isnull(@UnquotedSchema, @CleanSchema))
			and (@CleanType is null or t.name = isnull(@UnquotedType, @CleanType))
		order by s.name, t.name;

if @DoTable = 1
begin
	insert into #SkippedTypes (SchemaName, TypeName, Reason)
		select	s.name, tt.name, N''Memory-optimized table type is not supported''
		from sys.table_types tt
			inner join sys.schemas s on s.schema_id = tt.schema_id
		where tt.is_user_defined = 1
			and tt.is_memory_optimized = 1
			and (@SkipSchemaZ = 0 or s.name <> N''z'')
			and (@CleanSchema is null or s.name = isnull(@UnquotedSchema, @CleanSchema))
			and (@CleanType is null or tt.name = isnull(@UnquotedType, @CleanType))
		order by s.name, tt.name;

	;with TableTypes as
	(
		select	tt.user_type_id, tt.type_table_object_id ObjectID,
				s.name SchemaName, tt.name TypeName,
				quotename(s.name) + N''.'' + quotename(tt.name) QuotedName
		from sys.table_types tt
			inner join sys.schemas s on s.schema_id = tt.schema_id
		where tt.is_user_defined = 1
			and tt.is_memory_optimized = 0
			and (@SkipSchemaZ = 0 or s.name <> N''z'')
			and (@CleanSchema is null or s.name = isnull(@UnquotedSchema, @CleanSchema))
			and (@CleanType is null or tt.name = isnull(@UnquotedType, @CleanType))
	)
	insert into #RawTypes (PartName, SchemaName, TypeName, CreateStmt)
		select	''Table Type'',
				tt.SchemaName, tt.TypeName,
				N''create type '' + tt.QuotedName + N'' as table''
				+ nchar(13) + nchar(10) + N''(''
				+ cols.ColList
				+ isnull(idx.IdxList, N'''')
				+ isnull(chk.ChkList, N'''')
				+ nchar(13) + nchar(10) + N'');''
		from TableTypes tt
			cross apply (
							select	stuff((
											select	N'','' + nchar(13) + nchar(10) + nchar(9) + quotename(c.name)
													+ case
														when c.is_computed = 1 then
															N'' as '' + cc.definition
															+ iif(cc.is_persisted = 1, N'' persisted'', N'''')
															+ iif(cc.is_persisted = 1 and c.is_nullable = 0, N'' not null'', N'''')
														else
															N'' '' + case
																when ct.is_user_defined = 1 then quotename(schema_name(ct.schema_id)) + N''.'' + quotename(ct.name)
																else ct.name
																	+ case
																		when ct.name in (N''varchar'', N''char'', N''varbinary'', N''binary'') then N''('' + iif(c.max_length = -1, N''max'', convert(nvarchar(10), c.max_length)) + N'')''
																		when ct.name in (N''nvarchar'', N''nchar'') then N''('' + iif(c.max_length = -1, N''max'', convert(nvarchar(10), c.max_length / 2)) + N'')''
																		when ct.name in (N''decimal'', N''numeric'') then N''('' + convert(nvarchar(10), c.precision) + N'','' + convert(nvarchar(10), c.scale) + N'')''
																		when ct.name in (N''datetime2'', N''datetimeoffset'', N''time'') then N''('' + convert(nvarchar(10), c.scale) + N'')''
																		when ct.name = N''float'' then N''('' + convert(nvarchar(10), c.precision) + N'')''
																		when ct.name = N''xml'' and c.xml_collection_id <> 0 then N''('' + iif(c.is_xml_document = 1, N''document '', N''content '') + quotename(schema_name(x.schema_id)) + N''.'' + quotename(x.name) + N'')''
																		else N''''
																	  end
															  end
															+ case when c.collation_name is not null and ct.is_user_defined = 0 and ct.user_type_id <> 256 then N'' collate '' + c.collation_name else N'''' end
															+ case when c.is_identity = 1 then N'' identity('' + convert(nvarchar(100), ic.seed_value) + N'','' + convert(nvarchar(100), ic.increment_value) + N'')'' else N'''' end
															+ iif(c.is_rowguidcol = 1, N'' rowguidcol'', N'''')
															+ iif(c.is_nullable = 1, N'' null'', N'' not null'')
															+ case when dc.object_id is not null then N'' default '' + dc.definition else N'''' end
													  end
											from sys.columns c
												inner join sys.types ct on ct.user_type_id = c.user_type_id
												left join sys.computed_columns cc on cc.object_id = c.object_id and cc.column_id = c.column_id
												left join sys.identity_columns ic on ic.object_id = c.object_id and ic.column_id = c.column_id
												left join sys.xml_schema_collections x on x.xml_collection_id = c.xml_collection_id
												left join sys.default_constraints dc on dc.parent_object_id = c.object_id and dc.parent_column_id = c.column_id
											where c.object_id = tt.ObjectID
											order by c.column_id
											for xml path(''''), type
										).value(''.'', ''nvarchar(max)''), 1, 1, N'''') ColList
						) cols
			outer apply (
							select	(
										select	N'','' + nchar(13) + nchar(10) + nchar(9)
												+ case
													when i.is_primary_key = 1 then
														N''primary key '' + iif(i.type = 1, N''clustered'', N''nonclustered'') + N'' ('' + k.Cols + N'')''
														+ iif(i.ignore_dup_key = 1, N'' with (ignore_dup_key = on)'', N'''')
													when i.is_unique_constraint = 1 then
														N''unique '' + iif(i.type = 1, N''clustered'', N''nonclustered'') + N'' ('' + k.Cols + N'')''
														+ iif(i.ignore_dup_key = 1, N'' with (ignore_dup_key = on)'', N'''')
													else
														N''index '' + quotename(i.name) + N'' '' + iif(i.type = 1, N''clustered'', N''nonclustered'') + N'' ('' + k.Cols + N'')''
												  end
										from sys.indexes i
											cross apply (
															select	string_agg(cast(quotename(col_name(ic.object_id, ic.column_id)) + iif(ic.is_descending_key = 1, N'' desc'', N'' asc'') as nvarchar(max)), N'', '') within group (order by ic.key_ordinal) Cols
															from sys.index_columns ic
															where ic.object_id = i.object_id
																and ic.index_id = i.index_id
																and ic.key_ordinal > 0
														) k
										where i.object_id = tt.ObjectID
											and i.index_id > 0
											and i.type in (1, 2)
										order by case when i.is_primary_key = 1 then 1 when i.is_unique_constraint = 1 then 2 else 3 end, i.index_id
										for xml path(''''), type
									).value(''.'', ''nvarchar(max)'') IdxList
						) idx
			outer apply (
							select	(
										select	N'','' + nchar(13) + nchar(10) + nchar(9) + N''check '' + cc.definition
										from sys.check_constraints cc
										where cc.parent_object_id = tt.ObjectID
										order by cc.object_id
										for xml path(''''), type
									).value(''.'', ''nvarchar(max)'') ChkList
						) chk
		order by tt.SchemaName, tt.TypeName;
end;';

	exec @SourceExec	@MetaSQL,
						N'@CleanSchema nvarchar(258), @CleanType nvarchar(258), @DoAlias bit, @DoTable bit, @SkipSchemaZ bit',
						@CleanSchema = @CleanSchema,
						@CleanType = @CleanType,
						@DoAlias = @DoAlias,
						@DoTable = @DoTable,
						@SkipSchemaZ = @SkipSchemaZ;

	insert into #Script (PartName, Definition)
		select	PartName,
				N'if type_id(N''' + replace(quotename(SchemaName) + N'.' + quotename(TypeName), N'''', N'''''')
				+ N''') is null ' + CreateStmt
		from #RawTypes
		order by iif(PartName = 'Alias Type', 1, 2), SchemaName, TypeName;

	if exists (select 1 from #SkippedTypes)
	begin
		declare	@SkipMsg nvarchar(max);
		declare cSkip cursor local static forward_only read_only for
			select	N'Skipping user type ' + quotename(SchemaName) + N'.' + quotename(TypeName) + N': ' + Reason + N'.'
			from #SkippedTypes;
		open cSkip;
		fetch next from cSkip into @SkipMsg;
		while @@fetch_status = 0
		begin
			print @SkipMsg;
			fetch next from cSkip into @SkipMsg;
		end;
		close cSkip;
		deallocate cSkip;
	end;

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
				print N'Warning [z.usp_CopyUserType - ' + @PartName + N']: ' + z.fn_GetFullErrorMessage();
			else
				throw;
		end catch;
		fetch next from cSteps into @PartName, @SQL;
	end;
	close cSteps;
	deallocate cSteps;
end
go
