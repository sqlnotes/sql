/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/modules/1070%20Procedures/z.usp_CopySynonym.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/docs/reference/schema-copy.md#cross-database-metadata-copy-primitives

Scripts or copies user synonyms from a source database to a target database using
idempotent existence checks.
*/
create or alter procedure z.usp_CopySynonym
(
	@SourceDatabaseName nvarchar(max) = null,
	@TargetDatabaseName nvarchar(max) = null,
	@SchemaName nvarchar(258) = null,
	@SynonymName nvarchar(258) = null,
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
			@CleanSynonym nvarchar(258) = nullif(trim(@SynonymName), N'');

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

	create table #Syns (SchemaName nvarchar(128) not null, SynonymName nvarchar(128) not null, BaseObjectName nvarchar(1035) not null);
	create table #Script (Ordinal int identity(1, 1) not null primary key, PartName varchar(40) not null, Definition nvarchar(max) not null);

	declare	@MetaSQL nvarchar(max) = N'
declare	@UnquotedSchema nvarchar(128) = iif(left(@CleanSchema, 1) = N''['' and right(@CleanSchema, 1) = N'']'', parsename(@CleanSchema, 1), null),
		@UnquotedSyn nvarchar(128) = iif(left(@CleanSynonym, 1) = N''['' and right(@CleanSynonym, 1) = N'']'', parsename(@CleanSynonym, 1), null);

insert into #Syns (SchemaName, SynonymName, BaseObjectName)
	select	s.name, syn.name, syn.base_object_name
	from sys.synonyms syn
		inner join sys.schemas s on s.schema_id = syn.schema_id
	where syn.is_ms_shipped = 0
		and (@SkipSchemaZ = 0 or s.name <> N''z'')
		and (@CleanSchema is null or s.name = isnull(@UnquotedSchema, @CleanSchema))
		and (@CleanSynonym is null or syn.name = isnull(@UnquotedSyn, @CleanSynonym))
	order by s.name, syn.name;';

	exec @SourceExec	@MetaSQL,
						N'@CleanSchema nvarchar(258), @CleanSynonym nvarchar(258), @SkipSchemaZ bit',
						@CleanSchema = @CleanSchema,
						@CleanSynonym = @CleanSynonym,
						@SkipSchemaZ = @SkipSchemaZ;

	insert into #Script (PartName, Definition)
		select	'Synonym',
				N'if object_id(N''' + replace(quotename(SchemaName) + N'.' + quotename(SynonymName), N'''', N'''''')
				+ N''', N''SN'') is null create synonym ' + quotename(SchemaName) + N'.' + quotename(SynonymName)
				+ N' for ' + BaseObjectName + N';'
		from #Syns
		order by SchemaName, SynonymName;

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
				print N'Warning [z.usp_CopySynonym - ' + @PartName + N']: ' + z.fn_GetFullErrorMessage();
			else
				throw;
		end catch;
		fetch next from cSteps into @PartName, @SQL;
	end;
	close cSteps;
	deallocate cSteps;
end
go
