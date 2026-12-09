/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/030-Swap/modules/1070%20Procedures/z.usp_SwapTable.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/030-Swap/docs/readme.md

Atomically swaps a source table with a pre-populated target table within a caller-initiated
transaction, preserving constraints, indexes, foreign keys, triggers, identity continuity,
and permissions under the original table's names.
*/
create or alter procedure z.usp_SwapTable
(
	@TableName nvarchar(256),
	@Replacement nvarchar(256),
	@BackupTableName nvarchar(128) = null output,
	@DropBackupTable bit = 0,
	@WithCheck bit = 1,
	@ShowPlan bit = 0,
	@DatabaseName nvarchar(max) = null
)
as
begin
	set nocount on;
	if isnull(@ShowPlan, 0) = 0 and @@trancount = 0
		throw 50000, 'z.usp_SwapTable must be executed within an active transaction.', 1;

	declare	@TargetDatabase sysname, @UnquotedDatabaseName nvarchar(max);
	if @DatabaseName is null
		select	@TargetDatabase = db_name();
	else
	begin
		if datalength(@DatabaseName) >= 6
			and left(@DatabaseName, 1) = N'['
			and right(@DatabaseName, 1) = N']'
		begin
			declare	@InnerDatabaseName nvarchar(max) = substring(@DatabaseName, 2, (datalength(@DatabaseName) / 2) - 2);
			if charindex(N']', replace(@InnerDatabaseName, N']]', N'')) = 0
				select	@UnquotedDatabaseName = replace(@InnerDatabaseName, N']]', N']');
		end;

		if @UnquotedDatabaseName is not null and datalength(@UnquotedDatabaseName) <= 256
			select	@TargetDatabase = d.name
			from sys.databases d
			where d.name = @UnquotedDatabaseName collate catalog_default
				and datalength(d.name) = datalength(@UnquotedDatabaseName)
				and d.state = 0
				and has_dbaccess(d.name) = 1;

		if @TargetDatabase is null and datalength(@DatabaseName) <= 256
			select	@TargetDatabase = d.name
			from sys.databases d
			where d.name = @DatabaseName collate catalog_default
				and datalength(d.name) = datalength(@DatabaseName)
				and d.state = 0
				and has_dbaccess(d.name) = 1;

		if @TargetDatabase is null
			throw 50000, '@DatabaseName must identify an existing online accessible database.', 1;
	end;

	declare	@DatabaseExecutor nvarchar(300) = quotename(@TargetDatabase) + N'.sys.sp_executesql';

	-- Prevent concurrent swaps in the target database before resolving object IDs so calls never read stale metadata.
	if isnull(@ShowPlan, 0) = 0
	begin
		declare	@SwapLockResult int;
		exec @DatabaseExecutor	N'exec @SwapLockResult = sys.sp_getapplock @Resource = N''z.usp_SwapTable'', @LockMode = ''Exclusive'', @LockOwner = ''Transaction'', @LockTimeout = 0;',
								N'@SwapLockResult int output',
								@SwapLockResult = @SwapLockResult output;
		if isnull(@SwapLockResult, -999) < 0
			throw 50000, 'Another z.usp_SwapTable execution is already active in the target database.', 1;
	end;

	if parsename(@TableName, 3) is not null or parsename(@TableName, 4) is not null
		throw 50000, '@TableName must identify an existing user table in the target database.', 1;
	if parsename(@Replacement, 3) is not null or parsename(@Replacement, 4) is not null
		throw 50000, '@Replacement must identify an existing user table in the target database.', 1;

	declare	@SourceObjectID int, @TargetObjectID int,
			@SrcSchemaID int, @TgtSchemaID int,
			@SrcSchema sysname, @SrcTable sysname,
			@TgtSchema sysname, @TgtTable sysname;

	declare	@ResolveSQL nvarchar(max) = N'
select	@SourceObjectID = t.object_id, @SrcSchemaID = t.schema_id,
		@SrcSchema = schema_name(t.schema_id), @SrcTable = t.name
from sys.tables t
where t.object_id = object_id(@TableName, N''U'');

select	@TargetObjectID = t.object_id, @TgtSchemaID = t.schema_id,
		@TgtSchema = schema_name(t.schema_id), @TgtTable = t.name
from sys.tables t
where t.object_id = object_id(@Replacement, N''U'');';

	exec @DatabaseExecutor	@ResolveSQL,
							N'@TableName nvarchar(256), @Replacement nvarchar(256), @SourceObjectID int output, @TargetObjectID int output, @SrcSchemaID int output, @TgtSchemaID int output, @SrcSchema sysname output, @SrcTable sysname output, @TgtSchema sysname output, @TgtTable sysname output',
							@TableName = @TableName, @Replacement = @Replacement,
							@SourceObjectID = @SourceObjectID output, @TargetObjectID = @TargetObjectID output,
							@SrcSchemaID = @SrcSchemaID output, @TgtSchemaID = @TgtSchemaID output,
							@SrcSchema = @SrcSchema output, @SrcTable = @SrcTable output,
							@TgtSchema = @TgtSchema output, @TgtTable = @TgtTable output;

	if @SourceObjectID is null
		throw 50000, '@TableName must identify an existing user table in the target database.', 1;
	if @TargetObjectID is null
		throw 50000, '@Replacement must identify an existing user table in the target database.', 1;
	if @SourceObjectID = @TargetObjectID
		throw 50000, '@TableName and @Replacement must be different tables.', 1;

	declare	@UtcNow datetime2(6) = sysutcdatetime(),
			@UtcStamp nvarchar(22);
	select	@UtcStamp = convert(nvarchar(8), @UtcNow, 112)
						+ replace(convert(nvarchar(8), @UtcNow, 108), N':', N'')
						+ N'_' + right(N'000000' + cast(datepart(microsecond, @UtcNow) as nvarchar(6)), 6);

	select	@BackupTableName = nullif(trim(@BackupTableName), N'');
	if @BackupTableName is null
	begin
		declare @BackupSuffix nvarchar(30) = N'_Old_' + @UtcStamp;
		select	@BackupTableName = left(@SrcTable, 128 - len(@BackupSuffix)) + @BackupSuffix;
	end
	else
	begin
		if parsename(@BackupTableName, 2) is not null
			throw 50000, '@BackupTableName must be an unqualified table name without schema or database.', 1;
		select	@BackupTableName = isnull(parsename(@BackupTableName, 1), @BackupTableName);
		if nullif(trim(@BackupTableName), N'') is null or len(@BackupTableName) > 128
			throw 50000, '@BackupTableName is invalid.', 1;
	end;

	declare	@QuotedSource nvarchar(520) = quotename(@SrcSchema) + N'.' + quotename(@SrcTable),
			@QuotedTarget nvarchar(520) = quotename(@TgtSchema) + N'.' + quotename(@TgtTable),
			@QuotedBackup nvarchar(520) = quotename(@SrcSchema) + N'.' + quotename(@BackupTableName),
			@QuotedTargetInSrcSchema nvarchar(520) = quotename(@SrcSchema) + N'.' + quotename(@TgtTable);

	declare	@BackupObjectID int;
	exec @DatabaseExecutor	N'select @BackupObjectID = object_id(@QuotedBackup);',
							N'@QuotedBackup nvarchar(520), @BackupObjectID int output',
							@QuotedBackup = @QuotedBackup, @BackupObjectID = @BackupObjectID output;
	if @BackupObjectID is not null
		throw 50000, 'Backup table name already exists in the source schema.', 1;

	-- Lock source and target upfront during execution so metadata and identity last_value are read consistently.
	if isnull(@ShowPlan, 0) = 0
	begin
		declare @PreLockSQL nvarchar(max) = N'declare @LockDummy int; select top (0) @LockDummy = 1 from ' + @QuotedSource + N' with (tablockx, holdlock); select top (0) @LockDummy = 1 from ' + @QuotedTarget + N' with (tablockx, holdlock);';
		exec @DatabaseExecutor @PreLockSQL;
	end;

	create table #SwapFKs (Ordinal int identity(1, 1) not null primary key, Kind varchar(10) collate database_default not null, OrigName nvarchar(128) collate database_default not null, ParentObjectID int not null, ParentSchema nvarchar(128) collate database_default not null, ParentTable nvarchar(128) collate database_default not null, RefSchema nvarchar(128) collate database_default not null, RefTable nvarchar(128) collate database_default not null, ParentCols nvarchar(max) collate database_default not null, RefCols nvarchar(max) collate database_default not null, DeleteAction varchar(60) collate database_default not null, UpdateAction varchar(60) collate database_default not null, IsNotForReplication bit not null, IsDisabled bit not null, IsNotTrusted bit not null);
	create table #SwapChecks (Ordinal int identity(1, 1) not null primary key, OrigName nvarchar(128) collate database_default not null, Definition nvarchar(max) collate database_default not null, IsNotForReplication bit not null, IsDisabled bit not null, IsNotTrusted bit not null);
	create table #SwapOldConstraints (Ordinal int identity(1, 1) not null primary key, SchemaName nvarchar(128) collate database_default not null, OrigName nvarchar(128) collate database_default not null, TempOldName nvarchar(128) collate database_default);
	create table #SwapIndexMap (Ordinal int identity(1, 1) not null primary key, SourceIndexName nvarchar(128) collate database_default not null, TargetIndexName nvarchar(128) collate database_default not null, TempRename nvarchar(128) collate database_default, IsConstraint bit not null);
	create table #SwapDefaults (Ordinal int identity(1, 1) not null primary key, ColumnName nvarchar(128) collate database_default not null, SourceDefaultName nvarchar(128) collate database_default not null, SourceDefinition nvarchar(max) collate database_default not null);
	create table #SwapTargetDefaults (Ordinal int identity(1, 1) not null primary key, DefaultName nvarchar(128) collate database_default not null);
	create table #SwapTriggers (Ordinal int identity(1, 1) not null primary key, TriggerSchema nvarchar(128) collate database_default not null, TriggerName nvarchar(128) collate database_default not null, Definition nvarchar(max) collate database_default not null, IsDisabled bit not null, UsesAnsiNulls bit not null, UsesQuotedIdentifier bit not null, FirstInsert bit not null, LastInsert bit not null, FirstUpdate bit not null, LastUpdate bit not null, FirstDelete bit not null, LastDelete bit not null);
	create table #SwapPermissions (Ordinal int identity(1, 1) not null primary key, StateDesc nvarchar(60) collate database_default not null, PermissionName nvarchar(128) collate database_default not null, GranteeName nvarchar(128) collate database_default not null, ColumnName nvarchar(128) collate database_default);
	create table #SwapScript (Ordinal int identity(1, 1) not null primary key, PartName varchar(40) collate database_default not null, Definition nvarchar(max) collate database_default not null);

	-- Collect metadata from source and target tables inside the target database.
	declare	@IdentityIncrement decimal(38, 0), @SourceLastValue decimal(38, 0),
			@TargetLastValue decimal(38, 0), @ReseedValue decimal(38, 0),
			@HasUnsupportedTrigger bit,
			@MetadataSQL nvarchar(max) = N'
insert into #SwapFKs(
						Kind, OrigName, ParentObjectID, ParentSchema, ParentTable,
						RefSchema, RefTable, ParentCols, RefCols, DeleteAction, UpdateAction,
						IsNotForReplication, IsDisabled, IsNotTrusted
					)
	select	case
				when fk.parent_object_id = @SourceObjectID and fk.referenced_object_id = @SourceObjectID then ''Self''
				when fk.parent_object_id = @SourceObjectID then ''Outbound''
				else ''Inbound''
			end,
			fk.name,
			fk.parent_object_id,
			object_schema_name(fk.parent_object_id),
			object_name(fk.parent_object_id),
			object_schema_name(fk.referenced_object_id),
			object_name(fk.referenced_object_id),
			c.ParentCols,
			c.RefCols,
			replace(fk.delete_referential_action_desc, ''_'', '' ''),
			replace(fk.update_referential_action_desc, ''_'', '' ''),
			fk.is_not_for_replication,
			fk.is_disabled,
			fk.is_not_trusted
	from sys.foreign_keys fk
		cross apply (
						select	string_agg(cast(quotename(col_name(fkc.parent_object_id, fkc.parent_column_id)) as nvarchar(max)), N'','') within group (order by fkc.constraint_column_id) ParentCols,
								string_agg(cast(quotename(col_name(fkc.referenced_object_id, fkc.referenced_column_id)) as nvarchar(max)), N'','') within group (order by fkc.constraint_column_id) RefCols
						from sys.foreign_key_columns fkc
						where fkc.constraint_object_id = fk.object_id
					) c
	where fk.parent_object_id = @SourceObjectID
		or fk.referenced_object_id = @SourceObjectID
	order by fk.object_id;

insert into #SwapChecks (OrigName, Definition, IsNotForReplication, IsDisabled, IsNotTrusted)
	select	cc.name, cc.definition, cc.is_not_for_replication, cc.is_disabled, cc.is_not_trusted
	from sys.check_constraints cc
	where cc.parent_object_id = @SourceObjectID
	order by cc.object_id;

insert into #SwapOldConstraints (SchemaName, OrigName)
	select	object_schema_name(o.object_id), o.name
	from sys.objects o
	where o.parent_object_id = @SourceObjectID
		and o.type in (''PK'', ''UQ'', ''D'', ''C'')
	order by o.object_id;

;with Idx as
(
	select	i.object_id, i.index_id, i.name IndexName, i.type, i.is_primary_key, i.is_unique_constraint, i.is_unique,
			isnull(i.filter_definition, N'''') FilterDef,
			isnull(xi.xml_index_type_description + isnull(N''_'' + xi.secondary_type_desc, N''''), N'''') XmlType,
			isnull(string_agg(case when ic.key_ordinal > 0 or i.type = 3 then cast(quotename(col_name(ic.object_id, ic.column_id)) + iif(i.type in (1, 2), iif(ic.is_descending_key = 1, N'' desc'', N'' asc''), N'''') as nvarchar(max)) end, N'','') within group (order by ic.key_ordinal, ic.index_column_id), N'''') KeyCols,
			isnull(string_agg(case when ic.is_included_column = 1 or i.type = 6 then cast(quotename(col_name(ic.object_id, ic.column_id)) as nvarchar(max)) end, N'','') within group (order by ic.key_ordinal, ic.index_column_id), N'''') IncCols
	from sys.indexes i
		left join sys.xml_indexes xi on xi.object_id = i.object_id and xi.index_id = i.index_id
		left join sys.index_columns ic on ic.object_id = i.object_id and ic.index_id = i.index_id
	where i.object_id in (@SourceObjectID, @TargetObjectID)
		and i.index_id > 0
	group by i.object_id, i.index_id, i.name, i.type, i.is_primary_key, i.is_unique_constraint, i.is_unique, i.filter_definition, xi.xml_index_type_description, xi.secondary_type_desc
),
IdxRanked as
(
	select	*, row_number() over (partition by object_id, type, is_primary_key, is_unique_constraint, is_unique, KeyCols, IncCols, FilterDef, XmlType order by index_id) SigOrd
	from Idx
)
insert into #SwapIndexMap (SourceIndexName, TargetIndexName, IsConstraint)
	select	s.IndexName, t.IndexName, iif(s.is_primary_key = 1 or s.is_unique_constraint = 1, 1, 0)
	from IdxRanked s
		inner join IdxRanked t on t.object_id = @TargetObjectID
			and t.type = s.type
			and t.is_primary_key = s.is_primary_key
			and t.is_unique_constraint = s.is_unique_constraint
			and t.is_unique = s.is_unique
			and t.KeyCols = s.KeyCols
			and t.IncCols = s.IncCols
			and t.FilterDef = s.FilterDef
			and t.XmlType = s.XmlType
			and t.SigOrd = s.SigOrd
	where s.object_id = @SourceObjectID
	order by s.index_id;

insert into #SwapDefaults (ColumnName, SourceDefaultName, SourceDefinition)
	select	col_name(sd.parent_object_id, sd.parent_column_id),
			sd.name,
			sd.definition
	from sys.default_constraints sd
	where sd.parent_object_id = @SourceObjectID
	order by sd.parent_column_id;

insert into #SwapTargetDefaults (DefaultName)
	select	td.name
	from sys.default_constraints td
	where td.parent_object_id = @TargetObjectID
	order by td.parent_column_id;

select	@HasUnsupportedTrigger = iif(exists (
												select	1
												from sys.triggers tr
													left join sys.sql_modules m on m.object_id = tr.object_id
												where tr.parent_id = @SourceObjectID
													and tr.is_ms_shipped = 0
													and m.definition is null
											), 1, 0);

insert into #SwapTriggers(
							TriggerSchema, TriggerName, Definition, IsDisabled,
							UsesAnsiNulls, UsesQuotedIdentifier,
							FirstInsert, LastInsert, FirstUpdate, LastUpdate, FirstDelete, LastDelete
						)
	select	object_schema_name(tr.object_id),
			tr.name,
			m.definition,
			tr.is_disabled,
			m.uses_ansi_nulls,
			m.uses_quoted_identifier,
			isnull(objectproperty(tr.object_id, ''ExecIsFirstInsertTrigger''), 0),
			isnull(objectproperty(tr.object_id, ''ExecIsLastInsertTrigger''), 0),
			isnull(objectproperty(tr.object_id, ''ExecIsFirstUpdateTrigger''), 0),
			isnull(objectproperty(tr.object_id, ''ExecIsLastUpdateTrigger''), 0),
			isnull(objectproperty(tr.object_id, ''ExecIsFirstDeleteTrigger''), 0),
			isnull(objectproperty(tr.object_id, ''ExecIsLastDeleteTrigger''), 0)
	from sys.triggers tr
		inner join sys.sql_modules m on m.object_id = tr.object_id
	where tr.parent_id = @SourceObjectID
		and tr.is_ms_shipped = 0
		and m.definition is not null
	order by tr.object_id;

insert into #SwapPermissions (StateDesc, PermissionName, GranteeName, ColumnName)
	select	p.state_desc,
			p.permission_name,
			user_name(p.grantee_principal_id),
			case when p.minor_id > 0 then col_name(p.major_id, p.minor_id) end
	from sys.database_permissions p
	where p.class = 1
		and p.major_id = @SourceObjectID
		and p.state_desc in (''GRANT'', ''GRANT_WITH_GRANT_OPTION'', ''DENY'', ''REVOKE'')
	order by p.grantee_principal_id, p.minor_id,
		case p.state_desc when ''GRANT'' then 1 when ''GRANT_WITH_GRANT_OPTION'' then 2 when ''DENY'' then 3 else 4 end,
		p.permission_name;

select	@IdentityIncrement = convert(decimal(38, 0), increment_value),
		@SourceLastValue = convert(decimal(38, 0), last_value)
from sys.identity_columns
where object_id = @SourceObjectID;

if @SourceLastValue is not null
	select	@TargetLastValue = convert(decimal(38, 0), last_value)
	from sys.identity_columns
	where object_id = @TargetObjectID;';

	exec @DatabaseExecutor	@MetadataSQL,
							N'@SourceObjectID int, @TargetObjectID int, @IdentityIncrement decimal(38, 0) output, @SourceLastValue decimal(38, 0) output, @TargetLastValue decimal(38, 0) output, @HasUnsupportedTrigger bit output',
							@SourceObjectID = @SourceObjectID, @TargetObjectID = @TargetObjectID,
							@IdentityIncrement = @IdentityIncrement output,
							@SourceLastValue = @SourceLastValue output,
							@TargetLastValue = @TargetLastValue output,
							@HasUnsupportedTrigger = @HasUnsupportedTrigger output;

	if @HasUnsupportedTrigger = 1
		throw 50000, 'Source table has encrypted or non-T-SQL DML triggers that cannot be scripted and recreated.', 1;

	update #SwapOldConstraints
		set TempOldName = left(N'Old_' + @UtcStamp + N'_' + cast(Ordinal as nvarchar(10)) + N'_' + OrigName, 128);

	update #SwapIndexMap
		set TempRename = left(N'IX_SwapTmp_' + @UtcStamp + N'_' + cast(Ordinal as nvarchar(10)), 128);

	if @SourceLastValue is not null
	begin
		if @TargetLastValue is null
			select	@ReseedValue = @SourceLastValue + @IdentityIncrement;
		else if (@IdentityIncrement > 0 and @TargetLastValue < @SourceLastValue)
			or (@IdentityIncrement < 0 and @TargetLastValue > @SourceLastValue)
			select	@ReseedValue = @SourceLastValue;
	end;

	-- Build ordered swap plan.
	-- 1. Lock source, target, and referencing child tables in deterministic order.
	insert into #SwapScript (PartName, Definition)
		values ('Lock', N'declare @LockDummy int; select top (0) @LockDummy = 1 from ' + @QuotedSource + N' with (tablockx, holdlock);'),
			   ('Lock', N'declare @LockDummy int; select top (0) @LockDummy = 1 from ' + @QuotedTarget + N' with (tablockx, holdlock);');

	insert into #SwapScript (PartName, Definition)
		select	'Lock', N'declare @LockDummy int; select top (0) @LockDummy = 1 from ' + c.ChildTable + N' with (tablockx, holdlock);'
		from (
				select distinct ParentObjectID, quotename(ParentSchema) + N'.' + quotename(ParentTable) ChildTable
				from #SwapFKs
				where Kind = 'Inbound'
			) c
		order by c.ParentObjectID;

	-- 2. Rename source table A -> backup table A_tmp1.
	insert into #SwapScript (PartName, Definition)
		values ('Rename Source', N'exec sys.sp_rename @objname = N''' + replace(@QuotedSource, N'''', N'''''') + N''', @newname = N''' + replace(@BackupTableName, N'''', N'''''') + N''', @objtype = N''OBJECT'';');

	-- 3. Remove all FKs from/to A_tmp1.
	insert into #SwapScript (PartName, Definition)
		select	'Drop Old FK',
				N'alter table ' + iif(Kind in ('Outbound', 'Self'), @QuotedBackup, quotename(ParentSchema) + N'.' + quotename(ParentTable))
				+ N' drop constraint ' + quotename(OrigName) + N';'
		from #SwapFKs
		order by Ordinal;

	-- 4. Drop backup table (if requested) or free its schema-scoped constraint and trigger names.
	if isnull(@DropBackupTable, 0) = 1
	begin
		insert into #SwapScript (PartName, Definition)
			values ('Drop Backup', N'drop table ' + @QuotedBackup + N';');
	end
	else
	begin
		insert into #SwapScript (PartName, Definition)
			select	'Rename Old Constraint',
					N'exec sys.sp_rename @objname = N''' + replace(quotename(SchemaName) + N'.' + quotename(OrigName), N'''', N'''''')
					+ N''', @newname = N''' + replace(TempOldName, N'''', N'''''') + N''', @objtype = N''OBJECT'';'
			from #SwapOldConstraints
			order by Ordinal;

		insert into #SwapScript (PartName, Definition)
			select	'Drop Old Trigger',
					N'drop trigger ' + quotename(TriggerSchema) + N'.' + quotename(TriggerName) + N';'
			from #SwapTriggers
			order by Ordinal;
	end;

	-- Drop any existing defaults on replacement before schema transfer/rename so source defaults can be recreated cleanly.
	insert into #SwapScript (PartName, Definition)
		select	'Drop Target Default',
				N'alter table ' + @QuotedTarget + N' drop constraint ' + quotename(DefaultName) + N';'
		from #SwapTargetDefaults
		order by Ordinal;

	-- 5. Transfer target schema if needed, then rename A_tmp -> A.
	if @TgtSchemaID <> @SrcSchemaID
		insert into #SwapScript (PartName, Definition)
			values ('Transfer Target Schema', N'alter schema ' + quotename(@SrcSchema) + N' transfer ' + @QuotedTarget + N';');

	insert into #SwapScript (PartName, Definition)
		values ('Rename Target', N'exec sys.sp_rename @objname = N''' + replace(@QuotedTargetInSrcSchema, N'''', N'''''') + N''', @newname = N''' + replace(@SrcTable, N'''', N'''''') + N''', @objtype = N''OBJECT'';');

	-- 6. Rename matched PK/UQ/indexes on new A to old A's exact names (two-phase prevents collisions).
	insert into #SwapScript (PartName, Definition)
		select	'Rename Index Phase 1',
				N'exec sys.sp_rename @objname = N'''
				+ replace(iif(IsConstraint = 1, quotename(@SrcSchema) + N'.' + quotename(TargetIndexName), @QuotedSource + N'.' + quotename(TargetIndexName)), N'''', N'''''')
				+ N''', @newname = N''' + replace(TempRename, N'''', N'''''')
				+ N''', @objtype = N''' + iif(IsConstraint = 1, N'OBJECT', N'INDEX') + N''';'
		from #SwapIndexMap
		where TargetIndexName collate Latin1_General_100_BIN2 <> SourceIndexName collate Latin1_General_100_BIN2
		order by Ordinal;

	insert into #SwapScript (PartName, Definition)
		select	'Rename Index Phase 2',
				N'exec sys.sp_rename @objname = N'''
				+ replace(iif(IsConstraint = 1, quotename(@SrcSchema) + N'.' + quotename(TempRename), @QuotedSource + N'.' + quotename(TempRename)), N'''', N'''''')
				+ N''', @newname = N''' + replace(SourceIndexName, N'''', N'''''')
				+ N''', @objtype = N''' + iif(IsConstraint = 1, N'OBJECT', N'INDEX') + N''';'
		from #SwapIndexMap
		where TargetIndexName collate Latin1_General_100_BIN2 <> SourceIndexName collate Latin1_General_100_BIN2
		order by Ordinal;

	-- 7. Recreate all source default constraints with their original names and expressions.
	insert into #SwapScript (PartName, Definition)
		select	'Add Default',
				N'alter table ' + @QuotedSource + N' add constraint ' + quotename(SourceDefaultName)
				+ N' default ' + SourceDefinition + N' for ' + quotename(ColumnName) + N';'
		from #SwapDefaults
		order by Ordinal;

	-- 8. Add CHECK constraints back to new A.
	insert into #SwapScript (PartName, Definition)
		select	'Add Check',
				N'alter table ' + @QuotedSource + N' '
				+ iif(isnull(@WithCheck, 1) = 1 and IsNotTrusted = 0 and IsDisabled = 0, N'with check', N'with nocheck')
				+ N' add constraint ' + quotename(OrigName)
				+ N' check ' + iif(IsNotForReplication = 1, N'not for replication ', N'') + Definition + N';'
		from #SwapChecks
		order by Ordinal;

	insert into #SwapScript (PartName, Definition)
		select	'Disable Check',
				N'alter table ' + @QuotedSource + N' nocheck constraint ' + quotename(OrigName) + N';'
		from #SwapChecks
		where IsDisabled = 1
		order by Ordinal;

	-- 9. Add all FKs (outbound, self, inbound) back referencing new A.
	insert into #SwapScript (PartName, Definition)
		select	'Add FK',
				N'alter table ' + iif(Kind in ('Outbound', 'Self'), @QuotedSource, quotename(ParentSchema) + N'.' + quotename(ParentTable))
				+ N' ' + iif(isnull(@WithCheck, 1) = 1 and IsNotTrusted = 0 and IsDisabled = 0, N'with check', N'with nocheck')
				+ N' add constraint ' + quotename(OrigName)
				+ N' foreign key (' + ParentCols + N') references '
				+ iif(Kind in ('Inbound', 'Self'), @QuotedSource, quotename(RefSchema) + N'.' + quotename(RefTable))
				+ N' (' + RefCols + N')'
				+ N' on delete ' + lower(DeleteAction)
				+ N' on update ' + lower(UpdateAction)
				+ iif(IsNotForReplication = 1, N' not for replication', N'') + N';'
		from #SwapFKs
		order by Ordinal;

	insert into #SwapScript (PartName, Definition)
		select	'Disable FK',
				N'alter table ' + iif(Kind in ('Outbound', 'Self'), @QuotedSource, quotename(ParentSchema) + N'.' + quotename(ParentTable))
				+ N' nocheck constraint ' + quotename(OrigName) + N';'
		from #SwapFKs
		where IsDisabled = 1
		order by Ordinal;

	-- 10. Recreate DML triggers with original ANSI_NULLS / QUOTED_IDENTIFIER, disabled state, and order.
	insert into #SwapScript (PartName, Definition)
		select	'Add Trigger',
				N'exec sys.sp_executesql N''set ansi_nulls ' + iif(UsesAnsiNulls = 1, N'on', N'off')
				+ N'; set quoted_identifier ' + iif(UsesQuotedIdentifier = 1, N'on', N'off')
				+ N'; exec(@Def);'', N''@Def nvarchar(max)'', @Def = N''' + replace(Definition, N'''', N'''''') + N''';'
		from #SwapTriggers
		order by Ordinal;

	insert into #SwapScript (PartName, Definition)
		select	'Disable Trigger',
				N'disable trigger ' + quotename(TriggerSchema) + N'.' + quotename(TriggerName) + N' on ' + @QuotedSource + N';'
		from #SwapTriggers
		where IsDisabled = 1
		order by Ordinal;

	insert into #SwapScript (PartName, Definition)
		select	'Trigger Order',
				N'exec sys.sp_settriggerorder @triggername = N''' + replace(quotename(t.TriggerSchema) + N'.' + quotename(t.TriggerName), N'''', N'''''')
				+ N''', @order = ''' + o.OrderName + N''', @stmttype = ''' + o.StmtType + N''';'
		from #SwapTriggers t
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

	-- 11. Reapply table and column permissions.
	insert into #SwapScript (PartName, Definition)
		select	'Permission',
				case StateDesc
					when 'DENY' then N'deny '
					when 'REVOKE' then N'revoke '
					else N'grant '
				end
				+ lower(PermissionName)
				+ N' on object::' + @QuotedSource
				+ isnull(N' (' + quotename(ColumnName) + N')', N'')
				+ iif(StateDesc = 'REVOKE', N' from ', N' to ') + quotename(GranteeName)
				+ case StateDesc
					when 'GRANT_WITH_GRANT_OPTION' then N' with grant option'
					when 'REVOKE' then N' cascade'
					else N''
				end + N';'
		from #SwapPermissions
		order by Ordinal;

	-- 12. Maintain identity seed continuity (handles deleted tail rows and emptied tables).
	if @ReseedValue is not null
		insert into #SwapScript (PartName, Definition)
			values ('Identity Reseed', N'dbcc checkident(N''' + replace(@QuotedSource, N'''', N'''''') + N''', reseed, ' + cast(@ReseedValue as nvarchar(40)) + N') with no_infomsgs;');

	if isnull(@ShowPlan, 0) = 1
	begin
		select	Ordinal, PartName, Definition
		from #SwapScript
		order by Ordinal;
		return;
	end;

	-- Execute directly under the caller's active transaction with savepoint rollback on failure.
	declare	@SQL nvarchar(max);
	begin try
		save tran z_usp_SwapTable;
		declare cSwapSteps cursor local static forward_only for
			select	Definition
			from #SwapScript
			order by Ordinal;
		open cSwapSteps;
		fetch next from cSwapSteps into @SQL;
		while @@fetch_status = 0
		begin
			exec @DatabaseExecutor @SQL;
			fetch next from cSwapSteps into @SQL;
		end;
		close cSwapSteps;
		deallocate cSwapSteps;
	end try
	begin catch
		if xact_state() = 1
			rollback tran z_usp_SwapTable;
		throw;
	end catch;
end
go
