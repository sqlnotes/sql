/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/modules/1070%20Procedures/z.usp_CopySqlModule.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/docs/reference/schema-copy.md#cross-database-metadata-copy-primitives

Scripts or copies dependency-ordered views, functions, stored procedures, indexed views
(delegated to z.usp_CopyIndexedView in topological order when @IncludeIndexedViews = 1),
table/view DML triggers (preserving ANSI_NULLS, QUOTED_IDENTIFIER, disabled state, and
sp_settriggerorder), and database-level DDL triggers from a source database to a target
database using idempotent existence checks without rewriting sys.sql_modules definitions.
*/
create or alter procedure z.usp_CopySqlModule
(
	@SourceDatabaseName nvarchar(max) = null,
	@TargetDatabaseName nvarchar(max) = null,
	@ObjectTypes nvarchar(100) = null,
	@SchemaName nvarchar(258) = null,
	@ObjectName nvarchar(258) = null,
	@MapFileGroups bit = 1,
	@IncludeIndexedViews bit = 1,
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
			@DoMapFG bit = isnull(@MapFileGroups, 1),
			@DoIncludeIndexedViews bit = isnull(@IncludeIndexedViews, 1),
			@CleanSchema nvarchar(258) = nullif(trim(@SchemaName), N''),
			@CleanObject nvarchar(258) = nullif(trim(@ObjectName), N''),
			@CleanTypes nvarchar(100) = nullif(trim(@ObjectTypes), N'');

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

	create table #TypeFilter (ObjType varchar(10) not null primary key);
	if @CleanTypes is null
		insert into #TypeFilter (ObjType)
			values ('V'), ('FN'), ('IF'), ('TF'), ('P'), ('TR'), ('DDL');
	else
	begin
		insert into #TypeFilter (ObjType)
			select distinct upper(trim(value))
			from string_split(@CleanTypes, N',')
			where nullif(trim(value), N'') is not null;

		if not exists (select 1 from #TypeFilter)
			or exists (select 1 from #TypeFilter where ObjType not in ('V', 'FN', 'IF', 'TF', 'P', 'TR', 'DDL'))
			throw 50000, '@ObjectTypes must contain only comma-separated values from V, FN, IF, TF, P, TR, DDL.', 1;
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
	declare	@SkipSchemaZ bit = isnull(@ExcludeSchemaZ, @HasSchemaZ),
			@SkipCdc bit = iif(@CleanSchema is null and exists (select 1 from sys.databases where database_id = db_id(@SourceDatabase) and is_cdc_enabled = 1), 1, 0);

	create table #Modules(
							ObjectID int not null primary key, ObjType varchar(10) not null, SchemaName nvarchar(128) not null,
							ObjectName nvarchar(128) not null, QuotedName nvarchar(520) not null, Definition nvarchar(max) not null,
							UsesAnsiNulls bit not null, UsesQuotedIdentifier bit not null, IsSchemaBound bit not null,
							IsIndexedView bit not null, TopoLevel int null, TypeOrder tinyint not null
						);
	create table #ModuleDeps (ReferencingID int not null, ReferencedID int not null, primary key (ReferencingID, ReferencedID));
	create table #DmlTriggers(
								Ordinal int identity(1, 1) not null primary key, TriggerSchema nvarchar(128) not null, TriggerName nvarchar(128) not null,
								ParentSchema nvarchar(128) not null, ParentName nvarchar(128) not null, Definition nvarchar(max) not null,
								UsesAnsiNulls bit not null, UsesQuotedIdentifier bit not null, IsDisabled bit not null,
								FirstInsert bit not null, LastInsert bit not null, FirstUpdate bit not null, LastUpdate bit not null,
								FirstDelete bit not null, LastDelete bit not null
							);
	create table #DdlTriggers(
								Ordinal int identity(1, 1) not null primary key, TriggerName nvarchar(128) not null,
								Definition nvarchar(max) not null, UsesAnsiNulls bit not null, UsesQuotedIdentifier bit not null,
								IsDisabled bit not null
							);
	create table #SkippedModules (ObjectLabel nvarchar(520) not null, Reason nvarchar(200) not null);
	create table #Script (Ordinal int identity(1, 1) not null primary key, PartName varchar(40) not null, Definition nvarchar(max) not null);

	declare	@MetaSQL nvarchar(max) = N'
declare	@UnquotedSchema nvarchar(128) = iif(left(@CleanSchema, 1) = N''['' and right(@CleanSchema, 1) = N'']'', parsename(@CleanSchema, 1), null),
		@UnquotedObj nvarchar(128) = iif(left(@CleanObject, 1) = N''['' and right(@CleanObject, 1) = N'']'', parsename(@CleanObject, 1), null);

-- Record skipped CLR or encrypted schema-scoped modules.
insert into #SkippedModules (ObjectLabel, Reason)
	select	quotename(s.name) + N''.'' + quotename(o.name),
			case
				when o.type in (''FS'', ''FT'', ''PC'', ''TA'', ''AF'') then N''CLR module ('' + rtrim(o.type) + N'') is not supported''
				else N''Encrypted module (WITH ENCRYPTION) is not supported''
			end
	from sys.objects o
		inner join sys.schemas s on s.schema_id = o.schema_id
		left join sys.sql_modules m on m.object_id = o.object_id
	where o.is_ms_shipped = 0
		and s.name not in (N''sys'', N''INFORMATION_SCHEMA'')
		and (@SkipSchemaZ = 0 or s.name <> N''z'')
		and (@SkipCdc = 0 or s.name <> N''cdc'')
		and (@CleanSchema is null or s.name = isnull(@UnquotedSchema, @CleanSchema))
		and (@CleanObject is null or o.name = isnull(@UnquotedObj, @CleanObject))
		and (
				(
					o.type in (''FS'', ''FT'', ''PC'', ''TA'', ''AF'')
					and (
							(o.type in (''FS'', ''AF'') and exists (select 1 from #TypeFilter where ObjType = ''FN''))
							or (o.type = ''FT'' and exists (select 1 from #TypeFilter where ObjType in (''IF'', ''TF'')))
							or (o.type = ''PC'' and exists (select 1 from #TypeFilter where ObjType = ''P''))
							or (o.type = ''TA'' and exists (select 1 from #TypeFilter where ObjType = ''TR''))
						)
				)
				or (
					o.type in (''V'', ''FN'', ''IF'', ''TF'', ''P'', ''TR'')
					and m.definition is null
					and exists (select 1 from #TypeFilter tf where tf.ObjType collate Latin1_General_100_BIN2 = rtrim(o.type) collate Latin1_General_100_BIN2)
				)
			)
	order by s.name, o.name;

-- Schema-scoped views, functions, and stored procedures.
insert into #Modules(
						ObjectID, ObjType, SchemaName, ObjectName, QuotedName, Definition,
						UsesAnsiNulls, UsesQuotedIdentifier, IsSchemaBound, IsIndexedView, TypeOrder
					)
	select	o.object_id, rtrim(o.type), s.name, o.name, quotename(s.name) + N''.'' + quotename(o.name), m.definition,
			m.uses_ansi_nulls, m.uses_quoted_identifier, m.is_schema_bound,
			iv.IsIndexedView,
			case rtrim(o.type)
				when ''FN'' then 1
				when ''IF'' then 1
				when ''TF'' then 1
				when ''V'' then iif(iv.IsIndexedView = 1, 2, 3)
				else 4
			end
	from sys.objects o
		inner join sys.schemas s on s.schema_id = o.schema_id
		inner join sys.sql_modules m on m.object_id = o.object_id
		inner join #TypeFilter tf on tf.ObjType collate Latin1_General_100_BIN2 = rtrim(o.type) collate Latin1_General_100_BIN2
		cross apply (
						select	iif(
										o.type = ''V''
										and exists (select 1 from sys.indexes ci where ci.object_id = o.object_id and ci.index_id = 1 and ci.is_hypothetical = 0),
										1, 0
									) IsIndexedView
					) iv
	where o.is_ms_shipped = 0
		and o.type in (''V'', ''FN'', ''IF'', ''TF'', ''P'')
		and m.definition is not null
		and s.name not in (N''sys'', N''INFORMATION_SCHEMA'')
		and (@SkipSchemaZ = 0 or s.name <> N''z'')
		and (@SkipCdc = 0 or s.name <> N''cdc'')
		and (@DoIncludeIndexedViews = 1 or iv.IsIndexedView = 0)
		and (@CleanSchema is null or s.name = isnull(@UnquotedSchema, @CleanSchema))
		and (@CleanObject is null or o.name = isnull(@UnquotedObj, @CleanObject));

insert into #ModuleDeps (ReferencingID, ReferencedID)
	select distinct d.referencing_id, d.referenced_id
	from sys.sql_expression_dependencies d
		inner join #Modules a on a.ObjectID = d.referencing_id
		inner join #Modules b on b.ObjectID = d.referenced_id
	where d.referencing_id <> d.referenced_id
	union
	select distinct d.referencing_id, b.ObjectID
	from sys.sql_expression_dependencies d
		inner join #Modules a on a.ObjectID = d.referencing_id
		inner join #Modules b on b.SchemaName collate database_default = isnull(d.referenced_schema_name, a.SchemaName collate database_default)
			and b.ObjectName collate database_default = d.referenced_entity_name
	where d.referenced_id is null
		and d.referenced_server_name is null
		and d.referenced_database_name is null
		and d.referencing_id <> b.ObjectID;

-- Table/view DML triggers.
if exists (select 1 from #TypeFilter where ObjType = ''TR'')
	insert into #DmlTriggers(
								TriggerSchema, TriggerName, ParentSchema, ParentName, Definition,
								UsesAnsiNulls, UsesQuotedIdentifier, IsDisabled,
								FirstInsert, LastInsert, FirstUpdate, LastUpdate, FirstDelete, LastDelete
							)
		select	object_schema_name(tr.object_id), tr.name, ps.name, po.name, m.definition,
				m.uses_ansi_nulls, m.uses_quoted_identifier, tr.is_disabled,
				isnull(objectproperty(tr.object_id, ''ExecIsFirstInsertTrigger''), 0),
				isnull(objectproperty(tr.object_id, ''ExecIsLastInsertTrigger''), 0),
				isnull(objectproperty(tr.object_id, ''ExecIsFirstUpdateTrigger''), 0),
				isnull(objectproperty(tr.object_id, ''ExecIsLastUpdateTrigger''), 0),
				isnull(objectproperty(tr.object_id, ''ExecIsFirstDeleteTrigger''), 0),
				isnull(objectproperty(tr.object_id, ''ExecIsLastDeleteTrigger''), 0)
		from sys.triggers tr
			inner join sys.objects po on po.object_id = tr.parent_id
			inner join sys.schemas ps on ps.schema_id = po.schema_id
			inner join sys.sql_modules m on m.object_id = tr.object_id
		where tr.parent_class = 1
			and tr.is_ms_shipped = 0
			and po.is_ms_shipped = 0
			and m.definition is not null
			and ps.name not in (N''sys'', N''INFORMATION_SCHEMA'')
			and (@SkipSchemaZ = 0 or ps.name <> N''z'')
			and (@SkipCdc = 0 or ps.name <> N''cdc'')
			and (@CleanSchema is null or ps.name = isnull(@UnquotedSchema, @CleanSchema))
			and (@CleanObject is null or tr.name = isnull(@UnquotedObj, @CleanObject))
		order by ps.name, po.name, tr.name;

-- Database-level DDL triggers.
if @CleanSchema is null and exists (select 1 from #TypeFilter where ObjType = ''DDL'')
begin
	insert into #SkippedModules (ObjectLabel, Reason)
		select	quotename(tr.name), N''Encrypted or CLR database DDL trigger is not supported''
		from sys.triggers tr
			left join sys.sql_modules m on m.object_id = tr.object_id
		where tr.parent_class = 0
			and tr.is_ms_shipped = 0
			and m.definition is null
			and (@CleanObject is null or tr.name = isnull(@UnquotedObj, @CleanObject));

	insert into #DdlTriggers (TriggerName, Definition, UsesAnsiNulls, UsesQuotedIdentifier, IsDisabled)
		select	tr.name, m.definition, m.uses_ansi_nulls, m.uses_quoted_identifier, tr.is_disabled
		from sys.triggers tr
			inner join sys.sql_modules m on m.object_id = tr.object_id
		where tr.parent_class = 0
			and tr.is_ms_shipped = 0
			and m.definition is not null
			and (@CleanObject is null or tr.name = isnull(@UnquotedObj, @CleanObject))
		order by tr.name;
end;';

	exec @SourceExec	@MetaSQL,
						N'@CleanSchema nvarchar(258), @CleanObject nvarchar(258), @SkipSchemaZ bit, @SkipCdc bit, @DoIncludeIndexedViews bit',
						@CleanSchema = @CleanSchema,
						@CleanObject = @CleanObject,
						@SkipSchemaZ = @SkipSchemaZ,
						@SkipCdc = @SkipCdc,
						@DoIncludeIndexedViews = @DoIncludeIndexedViews;

	if exists (select 1 from #SkippedModules)
	begin
		declare	@SkipMsg nvarchar(max);
		declare cSkip cursor local static forward_only read_only for
			select	N'Skipping module ' + ObjectLabel + N': ' + Reason + N'.'
			from #SkippedModules;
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

	-- Kahn topological sort for views, functions, and procedures.
	declare	@Level int = 1, @Assigned int = 1;
	while @Assigned > 0
	begin
		update m
			set TopoLevel = @Level
		from #Modules m
		where m.TopoLevel is null
			and not exists (
								select	1
								from #ModuleDeps d
									inner join #Modules dep on dep.ObjectID = d.ReferencedID
								where d.ReferencingID = m.ObjectID
									and dep.TopoLevel is null
							);
		select	@Assigned = @@rowcount,
				@Level += 1;
	end;
	update #Modules
		set TopoLevel = @Level
	where TopoLevel is null;

	-- 1. Emit dependency-ordered views, functions, and procedures; delegate indexed views to
	--    z.usp_CopyIndexedView right at their topological position so WITH (NOEXPAND) callers compile.
	declare	@ModType varchar(10), @ModSchema nvarchar(128), @ModName nvarchar(128), @ModQuoted nvarchar(520),
			@ModDef nvarchar(max), @ModAnsi bit, @ModQuotedId bit, @ModIsIndexedView bit,
			@IvPlacement nvarchar(128) = iif(@DoMapFG = 1, N'MapByNameWithDefault', N'UseSourceObjectFileGroup'),
			@SubJson nvarchar(max);

	declare cEmitModules cursor local static forward_only read_only for
		select	ObjType, SchemaName, ObjectName, QuotedName, Definition, UsesAnsiNulls, UsesQuotedIdentifier, IsIndexedView
		from #Modules
		order by TopoLevel, TypeOrder, SchemaName, ObjectName;
	open cEmitModules;
	fetch next from cEmitModules into @ModType, @ModSchema, @ModName, @ModQuoted, @ModDef, @ModAnsi, @ModQuotedId, @ModIsIndexedView;
	while @@fetch_status = 0
	begin
		if @ModIsIndexedView = 1
		begin
			select	@SubJson = null;
			declare	@QuotedModSchema nvarchar(258) = quotename(@ModSchema),
					@QuotedModName nvarchar(258) = quotename(@ModName);
			exec z.usp_CopyIndexedView	@SourceDatabaseName = @SourceDatabase,
										@TargetDatabaseName = @TargetDatabase,
										@SchemaName = @QuotedModSchema,
										@ViewName = @QuotedModName,
										@FileGroupOrPartitionScheme = @IvPlacement,
										@ExcludeSchemaZ = @SkipSchemaZ,
										@ShowPlan = 2,
										@PlanJson = @SubJson output;

			insert into #Script (PartName, Definition)
				select	PartName, Definition
				from openjson(@SubJson) with (Ordinal int, PartName varchar(40), Definition nvarchar(max))
				order by Ordinal;
		end
		else
			insert into #Script (PartName, Definition)
				values(
						case @ModType
							when 'V' then 'View'
							when 'P' then 'Procedure'
							else 'Function'
						end,
						case
							when @ModSchema = N'dbo' then
								N'if object_id(N''' + replace(@ModQuoted, N'''', N'''''') + N''', N''' + @ModType + N''') is null '
								+ N'exec sys.sp_executesql N''set ansi_nulls ' + iif(@ModAnsi = 1, N'on', N'off')
								+ N'; set quoted_identifier ' + iif(@ModQuotedId = 1, N'on', N'off')
								+ N'; exec(@Def);'', N''@Def nvarchar(max)'', @Def = N''' + replace(@ModDef, N'''', N'''''') + N''';'
							else
								N'if object_id(N''' + replace(@ModQuoted, N'''', N'''''') + N''', N''' + @ModType + N''') is null begin '
								+ N'declare @__zDefSch sysname = schema_name(); '
								+ N'declare @__zPreID int = object_id(quotename(@__zDefSch) + N''.'' + quotename(N''' + replace(@ModName, N'''', N'''''') + N'''), N''' + @ModType + N'''); '
								+ N'exec sys.sp_executesql N''set ansi_nulls ' + iif(@ModAnsi = 1, N'on', N'off')
								+ N'; set quoted_identifier ' + iif(@ModQuotedId = 1, N'on', N'off')
								+ N'; exec(@Def);'', N''@Def nvarchar(max)'', @Def = N''' + replace(@ModDef, N'''', N'''''') + N'''; '
								+ N'if object_id(N''' + replace(@ModQuoted, N'''', N'''''') + N''', N''' + @ModType + N''') is null '
								+ N'and @__zPreID is null '
								+ N'and object_id(quotename(@__zDefSch) + N''.'' + quotename(N''' + replace(@ModName, N'''', N'''''') + N'''), N''' + @ModType + N''') is not null begin '
								+ N'declare @__zXfer nvarchar(max) = N''alter schema ' + replace(quotename(@ModSchema), N'''', N'''''') + N' transfer '' + quotename(@__zDefSch) + N''.'' + quotename(N''' + replace(@ModName, N'''', N'''''') + N''') + N'';''; exec(@__zXfer); end; end;'
						end
					);

		fetch next from cEmitModules into @ModType, @ModSchema, @ModName, @ModQuoted, @ModDef, @ModAnsi, @ModQuotedId, @ModIsIndexedView;
	end;
	close cEmitModules;
	deallocate cEmitModules;

	-- 2. Emit DML triggers, disabled state, and trigger order.
	insert into #Script (PartName, Definition)
		select	'DML Trigger',
				N'if object_id(N''' + replace(quotename(ParentSchema) + N'.' + quotename(ParentName), N'''', N'''''')
				+ N''') is not null and object_id(N''' + replace(quotename(TriggerSchema) + N'.' + quotename(TriggerName), N'''', N'''''')
				+ N''', N''TR'') is null '
				+ N'exec sys.sp_executesql N''set ansi_nulls ' + iif(UsesAnsiNulls = 1, N'on', N'off')
				+ N'; set quoted_identifier ' + iif(UsesQuotedIdentifier = 1, N'on', N'off')
				+ N'; exec(@Def);'', N''@Def nvarchar(max)'', @Def = N''' + replace(Definition, N'''', N'''''') + N''';'
		from #DmlTriggers
		order by Ordinal;

	insert into #Script (PartName, Definition)
		select	'Disable DML Trigger',
				N'if object_id(N''' + replace(quotename(TriggerSchema) + N'.' + quotename(TriggerName), N'''', N'''''')
				+ N''', N''TR'') is not null disable trigger '
				+ quotename(TriggerSchema) + N'.' + quotename(TriggerName)
				+ N' on ' + quotename(ParentSchema) + N'.' + quotename(ParentName) + N';'
		from #DmlTriggers
		where IsDisabled = 1
		order by Ordinal;

	insert into #Script (PartName, Definition)
		select	'Trigger Order',
				N'if object_id(N''' + replace(quotename(t.TriggerSchema) + N'.' + quotename(t.TriggerName), N'''', N'''''')
				+ N''', N''TR'') is not null exec sys.sp_settriggerorder @triggername = N'''
				+ replace(quotename(t.TriggerSchema) + N'.' + quotename(t.TriggerName), N'''', N'''''')
				+ N''', @order = ''' + o.OrderName + N''', @stmttype = ''' + o.StmtType + N''';'
		from #DmlTriggers t
			cross apply (values
							(t.FirstInsert, 'First', 'INSERT'),
							(t.LastInsert, 'Last', 'INSERT'),
							(t.FirstUpdate, 'First', 'UPDATE'),
							(t.LastUpdate, 'Last', 'UPDATE'),
							(t.FirstDelete, 'First', 'DELETE'),
							(t.LastDelete, 'Last', 'DELETE')
						) o(IsSet, OrderName, StmtType)
		where o.IsSet = 1
		order by t.Ordinal;

	-- 3. Emit database-level DDL triggers last (disable each disabled trigger immediately after creation).
	insert into #Script (PartName, Definition)
		select	s.PartName, s.Definition
		from #DdlTriggers t
			cross apply (values
							(
								1,
								'DDL Trigger',
								N'if not exists (select 1 from sys.triggers where parent_class = 0 and name = N'''
								+ replace(t.TriggerName, N'''', N'''''') + N''') '
								+ N'exec sys.sp_executesql N''set ansi_nulls ' + iif(t.UsesAnsiNulls = 1, N'on', N'off')
								+ N'; set quoted_identifier ' + iif(t.UsesQuotedIdentifier = 1, N'on', N'off')
								+ N'; exec(@Def);'', N''@Def nvarchar(max)'', @Def = N''' + replace(t.Definition, N'''', N'''''') + N''';'
							),
							(
								2,
								'Disable DDL Trigger',
								case
									when t.IsDisabled = 1 then
										N'if exists (select 1 from sys.triggers where parent_class = 0 and name = N'''
										+ replace(t.TriggerName, N'''', N'''''') + N''') disable trigger '
										+ quotename(t.TriggerName) + N' on database;'
								end
							)
						) s(StepOrd, PartName, Definition)
		where s.Definition is not null
		order by t.Ordinal, s.StepOrd;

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
				print N'Warning [z.usp_CopySqlModule - ' + @PartName + N']: ' + z.fn_GetFullErrorMessage();
			else
				throw;
		end catch;
		fetch next from cSteps into @PartName, @SQL;
	end;
	close cSteps;
	deallocate cSteps;
end
go
