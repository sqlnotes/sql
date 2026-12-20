/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/modules/1070%20Procedures/z.usp_CopyXmlSchemaCollection.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/docs/reference/schema-copy.md#cross-database-metadata-copy-primitives

Scripts or copies user XML schema collections from a source database to a target database
using idempotent existence checks.
*/
create or alter procedure z.usp_CopyXmlSchemaCollection
(
	@SourceDatabaseName nvarchar(max) = null,
	@TargetDatabaseName nvarchar(max) = null,
	@SchemaName nvarchar(258) = null,
	@CollectionName nvarchar(258) = null,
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
			@CleanCollection nvarchar(258) = nullif(trim(@CollectionName), N'');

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

	create table #XmlCols (SchemaName nvarchar(128) not null, CollectionName nvarchar(128) not null, XmlDef nvarchar(max) null);
	create table #Script (Ordinal int identity(1, 1) not null primary key, PartName varchar(40) not null, Definition nvarchar(max) not null);

	declare	@MetaSQL nvarchar(max) = N'
declare	@UnquotedSchema nvarchar(128) = iif(left(@CleanSchema, 1) = N''['' and right(@CleanSchema, 1) = N'']'', parsename(@CleanSchema, 1), null),
		@UnquotedCollection nvarchar(128) = iif(left(@CleanCollection, 1) = N''['' and right(@CleanCollection, 1) = N'']'', parsename(@CleanCollection, 1), null);

insert into #XmlCols (SchemaName, CollectionName, XmlDef)
	select	s.name, x.name, cast(xml_schema_namespace(s.name, x.name) as nvarchar(max))
	from sys.xml_schema_collections x
		inner join sys.schemas s on s.schema_id = x.schema_id
	where x.xml_collection_id > 1
		and (@SkipSchemaZ = 0 or s.name <> N''z'')
		and (@CleanSchema is null or s.name = isnull(@UnquotedSchema, @CleanSchema))
		and (@CleanCollection is null or x.name = isnull(@UnquotedCollection, @CleanCollection))
	order by s.name, x.name;';

	exec @SourceExec	@MetaSQL,
						N'@CleanSchema nvarchar(258), @CleanCollection nvarchar(258), @SkipSchemaZ bit',
						@CleanSchema = @CleanSchema,
						@CleanCollection = @CleanCollection,
						@SkipSchemaZ = @SkipSchemaZ;

	if exists (select 1 from #XmlCols where XmlDef is null)
	begin
		declare	@SkipXmlMsg nvarchar(max);
		declare cSkipXml cursor local static forward_only read_only for
			select	N'Skipping XML schema collection ' + quotename(SchemaName) + N'.' + quotename(CollectionName) + N': definition is not accessible.'
			from #XmlCols
			where XmlDef is null
			order by SchemaName, CollectionName;
		open cSkipXml;
		fetch next from cSkipXml into @SkipXmlMsg;
		while @@fetch_status = 0
		begin
			print @SkipXmlMsg;
			fetch next from cSkipXml into @SkipXmlMsg;
		end;
		close cSkipXml;
		deallocate cSkipXml;
	end;

	insert into #Script (PartName, Definition)
		select	'XML Schema Collection',
				N'if not exists (select 1 from sys.xml_schema_collections where schema_id = schema_id(N''' + replace(SchemaName, N'''', N'''''')
				+ N''') and name = N''' + replace(CollectionName, N'''', N'''''')
				+ N''') exec sys.sp_executesql N''set ansi_nulls, quoted_identifier, ansi_padding, ansi_warnings, arithabort, concat_null_yields_null on; set numeric_roundabort off; exec(@Def);'', N''@Def nvarchar(max)'', @Def = N''create xml schema collection '
				+ replace(quotename(SchemaName) + N'.' + quotename(CollectionName), N'''', N'''''') + N' as N'''''
				+ replace(replace(XmlDef, N'''', N''''''), N'''', N'''''') + N''''';'';'
		from #XmlCols
		where XmlDef is not null
		order by SchemaName, CollectionName;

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
				print N'Warning [z.usp_CopyXmlSchemaCollection - ' + @PartName + N']: ' + z.fn_GetFullErrorMessage();
			else
				throw;
		end catch;
		fetch next from cSteps into @PartName, @SQL;
	end;
	close cSteps;
	deallocate cSteps;
end
go
