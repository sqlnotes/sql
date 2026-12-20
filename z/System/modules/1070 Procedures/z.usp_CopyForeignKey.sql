/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/modules/1070%20Procedures/z.usp_CopyForeignKey.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/docs/reference/schema-copy.md#cross-database-metadata-copy-primitives

Scripts or copies table FOREIGN KEY constraints from a source database to a target
database using idempotent existence checks, preserving referential actions, trusted,
untrusted, disabled, and NOT FOR REPLICATION states.
*/
create or alter procedure z.usp_CopyForeignKey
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

	create table #FKs(
						Ordinal int identity(1, 1) not null primary key, ParentSchema nvarchar(128) not null, ParentTable nvarchar(128) not null,
						FKName nvarchar(128) not null, RefSchema nvarchar(128) not null, RefTable nvarchar(128) not null,
						ParentCols nvarchar(max) not null, RefCols nvarchar(max) not null, DeleteAction nvarchar(60) not null,
						UpdateAction nvarchar(60) not null, IsNotForReplication bit not null, IsDisabled bit not null, IsNotTrusted bit not null
					);
	create table #Script (Ordinal int identity(1, 1) not null primary key, PartName varchar(40) not null, Definition nvarchar(max) not null);

	declare	@MetaSQL nvarchar(max) = N'
declare	@UnquotedSchema nvarchar(128) = iif(left(@CleanSchema, 1) = N''['' and right(@CleanSchema, 1) = N'']'', parsename(@CleanSchema, 1), null),
		@UnquotedTable nvarchar(128) = iif(left(@CleanTable, 1) = N''['' and right(@CleanTable, 1) = N'']'', parsename(@CleanTable, 1), null);

insert into #FKs(
					ParentSchema, ParentTable, FKName, RefSchema, RefTable,
					ParentCols, RefCols, DeleteAction, UpdateAction,
					IsNotForReplication, IsDisabled, IsNotTrusted
				)
	select	ps.name, pt.name, fk.name, rs.name, rt.name,
			c.ParentCols, c.RefCols,
			replace(fk.delete_referential_action_desc, N''_'', N'' ''),
			replace(fk.update_referential_action_desc, N''_'', N'' ''),
			fk.is_not_for_replication, fk.is_disabled, fk.is_not_trusted
	from sys.foreign_keys fk
		inner join sys.tables pt on pt.object_id = fk.parent_object_id
		inner join sys.schemas ps on ps.schema_id = pt.schema_id
		inner join sys.tables rt on rt.object_id = fk.referenced_object_id
		inner join sys.schemas rs on rs.schema_id = rt.schema_id
		cross apply (
						select	string_agg(cast(quotename(col_name(fkc.parent_object_id, fkc.parent_column_id)) as nvarchar(max)), N'', '') within group (order by fkc.constraint_column_id) ParentCols,
								string_agg(cast(quotename(col_name(fkc.referenced_object_id, fkc.referenced_column_id)) as nvarchar(max)), N'', '') within group (order by fkc.constraint_column_id) RefCols
						from sys.foreign_key_columns fkc
						where fkc.constraint_object_id = fk.object_id
					) c
	where pt.is_ms_shipped = 0
		and rt.is_ms_shipped = 0
		and ps.name not in (N''sys'', N''INFORMATION_SCHEMA'')
		and rs.name not in (N''sys'', N''INFORMATION_SCHEMA'')
		and (@SkipSchemaZ = 0 or (ps.name <> N''z'' and rs.name <> N''z''))
		and (@CleanSchema is null or ps.name = isnull(@UnquotedSchema, @CleanSchema))
		and (@CleanTable is null or pt.name = isnull(@UnquotedTable, @CleanTable))
	order by ps.name, pt.name, fk.name;';

	exec @SourceExec	@MetaSQL,
						N'@CleanSchema nvarchar(258), @CleanTable nvarchar(258), @SkipSchemaZ bit',
						@CleanSchema = @CleanSchema,
						@CleanTable = @CleanTable,
						@SkipSchemaZ = @SkipSchemaZ;

	insert into #Script (PartName, Definition)
		select	'Foreign Key',
				N'if object_id(N''' + replace(quotename(ParentSchema) + N'.' + quotename(ParentTable), N'''', N'''''')
				+ N''', N''U'') is not null and object_id(N''' + replace(quotename(RefSchema) + N'.' + quotename(RefTable), N'''', N'''''')
				+ N''', N''U'') is not null and object_id(N''' + replace(quotename(ParentSchema) + N'.' + quotename(FKName), N'''', N'''''')
				+ N''', N''F'') is null alter table ' + quotename(ParentSchema) + N'.' + quotename(ParentTable) + N' '
				+ iif(@IsWithCheck = 1 and IsNotTrusted = 0 and IsDisabled = 0, N'with check', N'with nocheck')
				+ N' add constraint ' + quotename(FKName)
				+ N' foreign key (' + ParentCols + N') references '
				+ quotename(RefSchema) + N'.' + quotename(RefTable) + N' (' + RefCols + N')'
				+ N' on delete ' + lower(DeleteAction)
				+ N' on update ' + lower(UpdateAction)
				+ iif(IsNotForReplication = 1, N' not for replication', N'') + N';'
		from #FKs
		order by Ordinal;

	insert into #Script (PartName, Definition)
		select	'Disable Foreign Key',
				N'if exists (select 1 from sys.foreign_keys where object_id = object_id(N''' + replace(quotename(ParentSchema) + N'.' + quotename(FKName), N'''', N'''''')
				+ N''', N''F'') and parent_object_id = object_id(N''' + replace(quotename(ParentSchema) + N'.' + quotename(ParentTable), N'''', N'''''')
				+ N''', N''U'')) alter table ' + quotename(ParentSchema) + N'.' + quotename(ParentTable)
				+ N' nocheck constraint ' + quotename(FKName) + N';'
		from #FKs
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
				print N'Warning [z.usp_CopyForeignKey - ' + @PartName + N']: ' + z.fn_GetFullErrorMessage();
			else
				throw;
		end catch;
		fetch next from cSteps into @PartName, @SQL;
	end;
	close cSteps;
	deallocate cSteps;
end
go
