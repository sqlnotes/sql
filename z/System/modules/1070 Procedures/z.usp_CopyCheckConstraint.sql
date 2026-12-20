/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/modules/1070%20Procedures/z.usp_CopyCheckConstraint.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/docs/reference/schema-copy.md#cross-database-metadata-copy-primitives

Scripts or copies table CHECK constraints from a source database to a target database
using idempotent existence checks, preserving trusted, untrusted, disabled, and
NOT FOR REPLICATION states.
*/
create or alter procedure z.usp_CopyCheckConstraint
(
	@SourceDatabaseName nvarchar(max) = null,
	@TargetDatabaseName nvarchar(max) = null,
	@SchemaName nvarchar(258) = null,
	@TableName nvarchar(258) = null,
	@WithCheck bit = 1,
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
			@IsWithCheck bit = isnull(@WithCheck, 1),
			@CleanSchema nvarchar(258) = nullif(trim(@SchemaName), N''),
			@CleanTable nvarchar(258) = nullif(trim(@TableName), N'');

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

	create table #Checks(
							Ordinal int identity(1, 1) not null primary key, SchemaName nvarchar(128) not null, TableName nvarchar(128) not null,
							ConstraintName nvarchar(128) not null, CheckDefinition nvarchar(max) not null,
							IsNotForReplication bit not null, IsDisabled bit not null, IsNotTrusted bit not null
						);
	create table #Script (Ordinal int identity(1, 1) not null primary key, PartName varchar(40) not null, Definition nvarchar(max) not null);

	declare	@MetaSQL nvarchar(max) = N'
declare	@UnquotedSchema nvarchar(128) = iif(left(@CleanSchema, 1) = N''['' and right(@CleanSchema, 1) = N'']'', parsename(@CleanSchema, 1), null),
		@UnquotedTable nvarchar(128) = iif(left(@CleanTable, 1) = N''['' and right(@CleanTable, 1) = N'']'', parsename(@CleanTable, 1), null);

insert into #Checks(
						SchemaName, TableName, ConstraintName, CheckDefinition,
						IsNotForReplication, IsDisabled, IsNotTrusted
					)
	select	s.name, t.name, cc.name, cc.definition,
			cc.is_not_for_replication, cc.is_disabled, cc.is_not_trusted
	from sys.check_constraints cc
		inner join sys.tables t on t.object_id = cc.parent_object_id
		inner join sys.schemas s on s.schema_id = t.schema_id
	where t.is_ms_shipped = 0
		and s.name not in (N''sys'', N''INFORMATION_SCHEMA'')
		and (@SkipSchemaZ = 0 or s.name <> N''z'')
		and (@CleanSchema is null or s.name = isnull(@UnquotedSchema, @CleanSchema))
		and (@CleanTable is null or t.name = isnull(@UnquotedTable, @CleanTable))
	order by s.name, t.name, cc.name;';

	exec @SourceExec	@MetaSQL,
						N'@CleanSchema nvarchar(258), @CleanTable nvarchar(258), @SkipSchemaZ bit',
						@CleanSchema = @CleanSchema,
						@CleanTable = @CleanTable,
						@SkipSchemaZ = @SkipSchemaZ;

	insert into #Script (PartName, Definition)
		select	'Check Constraint',
				N'if object_id(N''' + replace(quotename(SchemaName) + N'.' + quotename(TableName), N'''', N'''''')
				+ N''', N''U'') is not null and object_id(N''' + replace(quotename(SchemaName) + N'.' + quotename(ConstraintName), N'''', N'''''')
				+ N''', N''C'') is null alter table ' + quotename(SchemaName) + N'.' + quotename(TableName) + N' '
				+ iif(@IsWithCheck = 1 and IsNotTrusted = 0 and IsDisabled = 0, N'with check', N'with nocheck')
				+ N' add constraint ' + quotename(ConstraintName)
				+ N' check ' + iif(IsNotForReplication = 1, N'not for replication ', N'') + CheckDefinition + N';'
		from #Checks
		order by Ordinal;

	insert into #Script (PartName, Definition)
		select	'Disable Check Constraint',
				N'if exists (select 1 from sys.check_constraints where object_id = object_id(N''' + replace(quotename(SchemaName) + N'.' + quotename(ConstraintName), N'''', N'''''')
				+ N''', N''C'') and parent_object_id = object_id(N''' + replace(quotename(SchemaName) + N'.' + quotename(TableName), N'''', N'''''')
				+ N''', N''U'')) alter table ' + quotename(SchemaName) + N'.' + quotename(TableName)
				+ N' nocheck constraint ' + quotename(ConstraintName) + N';'
		from #Checks
		where IsDisabled = 1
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
				print N'Warning [z.usp_CopyCheckConstraint - ' + @PartName + N']: ' + z.fn_GetFullErrorMessage();
			else
				throw;
		end catch;
		fetch next from cSteps into @PartName, @SQL;
	end;
	close cSteps;
	deallocate cSteps;
end
go
