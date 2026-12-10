/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/030-Swap/modules/1070%20Procedures/z.usp_SwapTable.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/030-Swap/docs/readme.md

Atomically swaps a source table with a pre-populated replacement table within a
caller-initiated transaction, preserving constraints, indexes, foreign keys, triggers,
identity continuity, ownership, and permissions under the original table's names.
*/
create or alter procedure z.usp_SwapTable
(
	@TableName nvarchar(max),
	@Replacement nvarchar(max),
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
			where d.name = @UnquotedDatabaseName
				and datalength(d.name) = datalength(@UnquotedDatabaseName)
				and d.state = 0
				and has_dbaccess(d.name) = 1;

		if @TargetDatabase is null and datalength(@DatabaseName) <= 256
			select	@TargetDatabase = d.name
			from sys.databases d
			where d.name = @DatabaseName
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
			@SourceSchemaID int, @TargetSchemaID int,
			@SourceSchema sysname, @SourceTable sysname,
			@TargetTable sysname;

	declare	@ResolveSQL nvarchar(max) = N'
select	@SourceObjectID = t.object_id, @SourceSchemaID = t.schema_id,
		@SourceSchema = schema_name(t.schema_id), @SourceTable = t.name
from sys.tables t
where t.object_id = object_id(@TableName, N''U'');

select	@TargetObjectID = t.object_id, @TargetSchemaID = t.schema_id,
		@TargetTable = t.name
from sys.tables t
where t.object_id = object_id(@Replacement, N''U'');';

	exec @DatabaseExecutor	@ResolveSQL,
							N'@TableName nvarchar(max), @Replacement nvarchar(max), @SourceObjectID int output, @TargetObjectID int output, @SourceSchemaID int output, @TargetSchemaID int output, @SourceSchema sysname output, @SourceTable sysname output, @TargetTable sysname output',
							@TableName = @TableName, @Replacement = @Replacement,
							@SourceObjectID = @SourceObjectID output, @TargetObjectID = @TargetObjectID output,
							@SourceSchemaID = @SourceSchemaID output, @TargetSchemaID = @TargetSchemaID output,
							@SourceSchema = @SourceSchema output, @SourceTable = @SourceTable output,
							@TargetTable = @TargetTable output;

	if @SourceObjectID is null
		throw 50000, '@TableName must identify an existing user table in the target database.', 1;
	if @TargetObjectID is null
		throw 50000, '@Replacement must identify an existing user table in the target database.', 1;
	if @SourceObjectID = @TargetObjectID
		throw 50000, '@TableName and @Replacement must be different tables.', 1;
	if @SourceSchemaID <> @TargetSchemaID
		throw 50000, '@TableName and @Replacement must be in the same schema.', 1;

	declare	@UtcNow datetime2(6) = sysutcdatetime(),
			@UtcStamp nvarchar(22);
	select	@UtcStamp = convert(nvarchar(8), @UtcNow, 112)
						+ replace(convert(nvarchar(8), @UtcNow, 108), N':', N'')
						+ N'_' + right(N'000000' + cast(datepart(microsecond, @UtcNow) as nvarchar(6)), 6);

	select	@BackupTableName = nullif(trim(@BackupTableName), N'');
	if @BackupTableName is null
	begin
		declare	@BackupSuffix nvarchar(30) = N'_Old_' + @UtcStamp;
		select	@BackupTableName = left(@SourceTable, 128 - len(@BackupSuffix)) + @BackupSuffix;
	end
	else
	begin
		if parsename(@BackupTableName, 2) is not null
			throw 50000, '@BackupTableName must be an unqualified table name without schema or database.', 1;
		select	@BackupTableName = isnull(parsename(@BackupTableName, 1), @BackupTableName);
		if nullif(trim(@BackupTableName), N'') is null or len(@BackupTableName) > 128
			throw 50000, '@BackupTableName is invalid.', 1;
	end;

	declare	@QuotedSource nvarchar(520) = quotename(@SourceSchema) + N'.' + quotename(@SourceTable),
			@QuotedTarget nvarchar(520) = quotename(@SourceSchema) + N'.' + quotename(@TargetTable),
			@QuotedBackup nvarchar(520) = quotename(@SourceSchema) + N'.' + quotename(@BackupTableName);

	declare	@BackupObjectID int;
	exec @DatabaseExecutor	N'select @BackupObjectID = object_id(@QuotedBackup);',
							N'@QuotedBackup nvarchar(520), @BackupObjectID int output',
							@QuotedBackup = @QuotedBackup, @BackupObjectID = @BackupObjectID output;
	if @BackupObjectID is not null
		throw 50000, 'Backup table name already exists in the source schema.', 1;

	-- Lock source and target in deterministic object_id order before reading metadata and identity values.
	if isnull(@ShowPlan, 0) = 0
	begin
		declare	@FirstLockTable nvarchar(520) = iif(@SourceObjectID < @TargetObjectID, @QuotedSource, @QuotedTarget),
				@SecondLockTable nvarchar(520) = iif(@SourceObjectID < @TargetObjectID, @QuotedTarget, @QuotedSource);
		declare	@PreLockSQL nvarchar(max) = N'declare @LockDummy int; '
											+ N'select top (0) @LockDummy = 1 from ' + @FirstLockTable + N' with (tablockx, holdlock); '
											+ N'select top (0) @LockDummy = 1 from ' + @SecondLockTable + N' with (tablockx, holdlock);';
		exec @DatabaseExecutor @PreLockSQL;
	end;

	create table #SwapFKs (Ordinal int identity(1, 1) not null primary key, Kind varchar(10) not null, OrigName nvarchar(128) not null, ParentObjectID int not null, ParentSchema nvarchar(128) not null, ParentTable nvarchar(128) not null, RefObjectID int not null, RefSchema nvarchar(128) not null, RefTable nvarchar(128) not null, ParentCols nvarchar(max) not null, RefCols nvarchar(max) not null, DeleteAction varchar(60) not null, UpdateAction varchar(60) not null, IsNotForReplication bit not null, IsDisabled bit not null, IsNotTrusted bit not null);
	create table #SwapChecks (Ordinal int identity(1, 1) not null primary key, OrigName nvarchar(128) not null, Definition nvarchar(max) not null, IsNotForReplication bit not null, IsDisabled bit not null, IsNotTrusted bit not null);
	create table #SwapOldConstraints (Ordinal int identity(1, 1) not null primary key, SchemaName nvarchar(128) not null, OrigName nvarchar(128) not null, TempOldName nvarchar(128));
	create table #SwapIndexMap (Ordinal int identity(1, 1) not null primary key, SourceIndexName nvarchar(128) not null, TargetIndexName nvarchar(128) not null, TempRename nvarchar(128), IsConstraint bit not null);
	create table #SwapDefaults (Ordinal int identity(1, 1) not null primary key, ColumnName nvarchar(128) not null, SourceDefaultName nvarchar(128) not null, SourceDefinition nvarchar(max) not null);
	create table #SwapTargetConstraints (Ordinal int identity(1, 1) not null primary key, ConstraintType char(1) not null, ConstraintName nvarchar(128) not null, RefObjectID int, RefSchema nvarchar(128), RefTable nvarchar(128));
	create table #SwapTriggers (Ordinal int identity(1, 1) not null primary key, TriggerSchema nvarchar(128) not null, TriggerName nvarchar(128) not null, Definition nvarchar(max) not null, IsDisabled bit not null, UsesAnsiNulls bit not null, UsesQuotedIdentifier bit not null, ExecAsPrincipalID int, ExecAsUser nvarchar(128), FirstInsert bit not null, LastInsert bit not null, FirstUpdate bit not null, LastUpdate bit not null, FirstDelete bit not null, LastDelete bit not null);
	create table #SwapPermissions (Ordinal int identity(1, 1) not null primary key, Side char(1) not null, StateDesc nvarchar(60) not null, PermissionName nvarchar(128) not null, GranteeName nvarchar(128) not null, GrantorName nvarchar(128), IsOwnerGrant bit not null, ColumnName nvarchar(128), GrantDepth int not null, MinorID int not null);
	create table #SwapScript (Ordinal int identity(1, 1) not null primary key, PartName varchar(40) not null, Definition nvarchar(max) not null);

	-- Collect metadata from source and target tables inside the target database.
	declare	@SourceOwnerID int, @SourceOwnerName nvarchar(128), @TargetOwnerID int,
			@HasTargetIdentity bit = 0, @IdentityIncrement decimal(38, 0),
			@SourceLastValue decimal(38, 0), @SourceIdentCurrent decimal(38, 0),
			@TargetLastValue decimal(38, 0), @TargetIdentCurrent decimal(38, 0),
			@TargetIdentityMin decimal(38, 0), @TargetIdentityMax decimal(38, 0),
			@ReseedValue decimal(38, 0), @HasUnsupportedTrigger bit,
			@MetadataSQL nvarchar(max) = N'
insert into #SwapFKs(
						Kind, OrigName, ParentObjectID, ParentSchema, ParentTable,
						RefObjectID, RefSchema, RefTable, ParentCols, RefCols, DeleteAction, UpdateAction,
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
			fk.referenced_object_id,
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
	where (fk.parent_object_id = @SourceObjectID or fk.referenced_object_id = @SourceObjectID)
		and fk.parent_object_id <> @TargetObjectID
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

;with IdxKeys as
(
	select	ic.object_id, ic.index_id,
			string_agg(cast(quotename(col_name(ic.object_id, ic.column_id)) + iif(i.type in (1, 2), iif(ic.is_descending_key = 1, N'' desc'', N'' asc''), N'''') as nvarchar(max)), N'','') within group (order by ic.key_ordinal, ic.index_column_id) KeyCols
	from sys.indexes i
		inner join sys.index_columns ic on ic.object_id = i.object_id and ic.index_id = i.index_id
	where i.object_id in (@SourceObjectID, @TargetObjectID)
		and i.index_id > 0
		and (ic.key_ordinal > 0 or i.type = 3)
	group by ic.object_id, ic.index_id
),
IdxInc as
(
	select	ic.object_id, ic.index_id,
			string_agg(cast(quotename(col_name(ic.object_id, ic.column_id)) as nvarchar(max)), N'','') within group (order by col_name(ic.object_id, ic.column_id)) IncCols
	from sys.indexes i
		inner join sys.index_columns ic on ic.object_id = i.object_id and ic.index_id = i.index_id
	where i.object_id in (@SourceObjectID, @TargetObjectID)
		and i.index_id > 0
		and (ic.is_included_column = 1 or i.type = 6)
	group by ic.object_id, ic.index_id
),
Idx as
(
	select	i.object_id, i.index_id, i.name IndexName, i.type, i.is_primary_key, i.is_unique_constraint, i.is_unique,
			isnull(i.filter_definition, N'''') FilterDef,
			isnull(xi.xml_index_type_description + isnull(N''_'' + xi.secondary_type_desc, N''''), N'''') XmlType,
			isnull(kc.KeyCols, N'''') KeyCols,
			isnull(inc.IncCols, N'''') IncCols
	from sys.indexes i
		left join sys.xml_indexes xi on xi.object_id = i.object_id and xi.index_id = i.index_id
		left join IdxKeys kc on kc.object_id = i.object_id and kc.index_id = i.index_id
		left join IdxInc inc on inc.object_id = i.object_id and inc.index_id = i.index_id
	where i.object_id in (@SourceObjectID, @TargetObjectID)
		and i.index_id > 0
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

insert into #SwapTargetConstraints (ConstraintType, ConstraintName, RefObjectID, RefSchema, RefTable)
	select	o.type,
			o.name,
			fk.referenced_object_id,
			object_schema_name(fk.referenced_object_id),
			object_name(fk.referenced_object_id)
	from sys.objects o
		left join sys.foreign_keys fk on fk.object_id = o.object_id
	where o.parent_object_id = @TargetObjectID
		and o.type in (''F'', ''C'', ''D'')
	order by o.object_id;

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
							UsesAnsiNulls, UsesQuotedIdentifier, ExecAsPrincipalID, ExecAsUser,
							FirstInsert, LastInsert, FirstUpdate, LastUpdate, FirstDelete, LastDelete
						)
	select	object_schema_name(tr.object_id),
			tr.name,
			m.definition,
			tr.is_disabled,
			m.uses_ansi_nulls,
			m.uses_quoted_identifier,
			m.execute_as_principal_id,
			case when m.execute_as_principal_id > 0 then user_name(m.execute_as_principal_id) end,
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

;with RawPerms as
(
	select	x.Side,
			p.major_id,
			p.minor_id,
			p.permission_name PermissionName,
			p.state_desc StateDesc,
			p.grantor_principal_id GrantorPrincipalID,
			p.grantee_principal_id GranteePrincipalID,
			user_name(p.grantor_principal_id) GrantorName,
			user_name(p.grantee_principal_id) GranteeName,
			case when p.minor_id > 0 then col_name(p.major_id, p.minor_id) end ColumnName,
			iif(p.grantor_principal_id = isnull(t.principal_id, s.principal_id), 1, 0) IsOwnerGrant
	from (values
			(''S'', @SourceObjectID),
			(''T'', @TargetObjectID)
		 ) x(Side, ObjectID)
		inner join sys.tables t on t.object_id = x.ObjectID
		inner join sys.schemas s on s.schema_id = t.schema_id
		inner join sys.database_permissions p on p.class = 1 and p.major_id = x.ObjectID
	where p.state_desc in (''GRANT'', ''GRANT_WITH_GRANT_OPTION'', ''DENY'')
		or (x.Side = ''S'' and p.state_desc = ''REVOKE'')
),
GrantChain as
(
	select	r.Side, r.major_id, r.minor_id, r.PermissionName, r.StateDesc, r.GrantorPrincipalID, r.GranteePrincipalID,
			0 Depth,
			cast(N'','' + cast(r.GrantorPrincipalID as nvarchar(20)) + N'','' + cast(r.GranteePrincipalID as nvarchar(20)) + N'','' as nvarchar(max)) Visited
	from RawPerms r
	where r.IsOwnerGrant = 1
	union all
	select	c.Side, c.major_id, c.minor_id, c.PermissionName, c.StateDesc, c.GrantorPrincipalID, c.GranteePrincipalID,
			p.Depth + 1,
			p.Visited + cast(c.GranteePrincipalID as nvarchar(20)) + N'',''
	from GrantChain p
		inner join RawPerms c on c.Side = p.Side
			and c.major_id = p.major_id
			and c.PermissionName = p.PermissionName
			and c.GrantorPrincipalID = p.GranteePrincipalID
			and c.IsOwnerGrant = 0
			and (c.minor_id = p.minor_id or p.minor_id = 0)
	where p.StateDesc = ''GRANT_WITH_GRANT_OPTION''
		and p.Depth < 32
		and charindex(N'','' + cast(c.GranteePrincipalID as nvarchar(20)) + N'','', p.Visited) = 0
),
PermDepth as
(
	select	Side, major_id, minor_id, PermissionName, GrantorPrincipalID, GranteePrincipalID,
			min(Depth) GrantDepth
	from GrantChain
	group by Side, major_id, minor_id, PermissionName, GrantorPrincipalID, GranteePrincipalID
)
insert into #SwapPermissions(
								Side, StateDesc, PermissionName, GranteeName, GrantorName,
								IsOwnerGrant, ColumnName, GrantDepth, MinorID
							)
	select	r.Side,
			r.StateDesc,
			r.PermissionName,
			r.GranteeName,
			r.GrantorName,
			r.IsOwnerGrant,
			r.ColumnName,
			isnull(d.GrantDepth, 999),
			r.minor_id
	from RawPerms r
		left join PermDepth d on d.Side = r.Side
			and d.major_id = r.major_id
			and d.minor_id = r.minor_id
			and d.PermissionName = r.PermissionName
			and d.GrantorPrincipalID = r.GrantorPrincipalID
			and d.GranteePrincipalID = r.GranteePrincipalID
	order by r.Side,
		isnull(d.GrantDepth, 999),
		r.minor_id,
		case r.StateDesc when ''GRANT_WITH_GRANT_OPTION'' then 1 when ''GRANT'' then 2 when ''DENY'' then 3 else 4 end,
		r.GranteePrincipalID,
		r.GrantorPrincipalID,
		r.PermissionName;

select	@SourceOwnerID = s.principal_id,
		@SourceOwnerName = case when s.principal_id is not null then user_name(s.principal_id) end,
		@TargetOwnerID = t.principal_id
from sys.tables s
	inner join sys.tables t on t.object_id = @TargetObjectID
where s.object_id = @SourceObjectID;

select	@HasTargetIdentity = iif(ti.object_id is not null, 1, 0),
		@IdentityIncrement = convert(decimal(38, 0), isnull(ti.increment_value, si.increment_value)),
		@SourceLastValue = convert(decimal(38, 0), si.last_value),
		@SourceIdentCurrent = case when si.last_value is null then convert(decimal(38, 0), ident_current(@QuotedSource)) end,
		@TargetLastValue = convert(decimal(38, 0), ti.last_value),
		@TargetIdentCurrent = case when ti.object_id is not null and ti.last_value is null then convert(decimal(38, 0), ident_current(@QuotedTarget)) end,
		@TargetIdentityMin = case
								when ti.object_id is null then null
								when type_name(ti.system_type_id) = N''tinyint'' then cast(0 as decimal(38, 0))
								when type_name(ti.system_type_id) = N''smallint'' then cast(-32768 as decimal(38, 0))
								when type_name(ti.system_type_id) = N''int'' then cast(-2147483648 as decimal(38, 0))
								when type_name(ti.system_type_id) = N''bigint'' then cast(-9223372036854775808 as decimal(38, 0))
								else -cast(replicate(N''9'', ti.precision) as decimal(38, 0))
							end,
		@TargetIdentityMax = case
								when ti.object_id is null then null
								when type_name(ti.system_type_id) = N''tinyint'' then cast(255 as decimal(38, 0))
								when type_name(ti.system_type_id) = N''smallint'' then cast(32767 as decimal(38, 0))
								when type_name(ti.system_type_id) = N''int'' then cast(2147483647 as decimal(38, 0))
								when type_name(ti.system_type_id) = N''bigint'' then cast(9223372036854775807 as decimal(38, 0))
								else cast(replicate(N''9'', ti.precision) as decimal(38, 0))
							end
from sys.identity_columns si
	left join sys.identity_columns ti on ti.object_id = @TargetObjectID
where si.object_id = @SourceObjectID;';

	exec @DatabaseExecutor	@MetadataSQL,
							N'@SourceObjectID int, @TargetObjectID int, @QuotedSource nvarchar(520), @QuotedTarget nvarchar(520), @SourceOwnerID int output, @SourceOwnerName nvarchar(128) output, @TargetOwnerID int output, @HasTargetIdentity bit output, @IdentityIncrement decimal(38, 0) output, @SourceLastValue decimal(38, 0) output, @SourceIdentCurrent decimal(38, 0) output, @TargetLastValue decimal(38, 0) output, @TargetIdentCurrent decimal(38, 0) output, @TargetIdentityMin decimal(38, 0) output, @TargetIdentityMax decimal(38, 0) output, @HasUnsupportedTrigger bit output',
							@SourceObjectID = @SourceObjectID, @TargetObjectID = @TargetObjectID,
							@QuotedSource = @QuotedSource, @QuotedTarget = @QuotedTarget,
							@SourceOwnerID = @SourceOwnerID output, @SourceOwnerName = @SourceOwnerName output, @TargetOwnerID = @TargetOwnerID output,
							@HasTargetIdentity = @HasTargetIdentity output, @IdentityIncrement = @IdentityIncrement output,
							@SourceLastValue = @SourceLastValue output, @SourceIdentCurrent = @SourceIdentCurrent output,
							@TargetLastValue = @TargetLastValue output, @TargetIdentCurrent = @TargetIdentCurrent output,
							@TargetIdentityMin = @TargetIdentityMin output, @TargetIdentityMax = @TargetIdentityMax output,
							@HasUnsupportedTrigger = @HasUnsupportedTrigger output;

	if @HasUnsupportedTrigger = 1
		throw 50000, 'Source table has encrypted or non-T-SQL DML triggers that cannot be scripted and recreated.', 1;

	update #SwapOldConstraints
		set TempOldName = left(N'Old_' + @UtcStamp + N'_' + cast(Ordinal as nvarchar(10)) + N'_' + OrigName, 128);

	update #SwapIndexMap
		set TempRename = left(N'IX_SwapTmp_' + @UtcStamp + N'_' + cast(Ordinal as nvarchar(10)), 128);

	if @HasTargetIdentity = 1
	begin
		if @SourceLastValue is not null
			and @TargetLastValue is null
			and (
					(@IdentityIncrement > 0 and @SourceLastValue > @TargetIdentityMax - @IdentityIncrement)
					or (@IdentityIncrement < 0 and @SourceLastValue < @TargetIdentityMin - @IdentityIncrement)
				)
			throw 50000, 'Cannot reseed an unpopulated replacement table because the source identity value is exhausted.', 1;

		select	@ReseedValue = case
									when @SourceLastValue is not null and @TargetLastValue is not null then
										case
											when (@IdentityIncrement > 0 and @TargetLastValue < @SourceLastValue)
												or (@IdentityIncrement < 0 and @TargetLastValue > @SourceLastValue)
											then @SourceLastValue
										end
									when @SourceLastValue is not null and @TargetLastValue is null then
										case
											when @TargetIdentCurrent is null
												or (@IdentityIncrement > 0 and @TargetIdentCurrent < @SourceLastValue + @IdentityIncrement)
												or (@IdentityIncrement < 0 and @TargetIdentCurrent > @SourceLastValue + @IdentityIncrement)
											then @SourceLastValue + @IdentityIncrement
										end
									when @SourceLastValue is null and @TargetLastValue is null and @SourceIdentCurrent is not null and @TargetIdentCurrent is not null then
										case
											when (@IdentityIncrement > 0 and @TargetIdentCurrent < @SourceIdentCurrent)
												or (@IdentityIncrement < 0 and @TargetIdentCurrent > @SourceIdentCurrent)
											then @SourceIdentCurrent
										end
									when @SourceLastValue is null and @TargetLastValue is not null and @SourceIdentCurrent is not null then
										case
											when (@IdentityIncrement > 0 and @TargetLastValue <= @TargetIdentityMax - @IdentityIncrement and @TargetLastValue + @IdentityIncrement < @SourceIdentCurrent)
												or (@IdentityIncrement < 0 and @TargetLastValue >= @TargetIdentityMin - @IdentityIncrement and @TargetLastValue + @IdentityIncrement > @SourceIdentCurrent)
											then @SourceIdentCurrent - @IdentityIncrement
										end
								end;
	end;

	-- Build ordered swap plan.
	-- 1. Lock all involved tables (source, target, external inbound children, external outbound parents) in deterministic object_id order.
	insert into #SwapScript (PartName, Definition)
		select	'Lock', N'declare @LockDummy int; select top (0) @LockDummy = 1 from ' + l.QuotedName + N' with (tablockx, holdlock);'
		from (
				select	@SourceObjectID ObjectID, @QuotedSource QuotedName
				union
				select	@TargetObjectID ObjectID, @QuotedTarget QuotedName
				union
				select	ParentObjectID ObjectID, quotename(ParentSchema) + N'.' + quotename(ParentTable) QuotedName
				from #SwapFKs
				where Kind = 'Inbound'
				union
				select	RefObjectID ObjectID, quotename(RefSchema) + N'.' + quotename(RefTable) QuotedName
				from #SwapFKs
				where Kind = 'Outbound'
				union
				select	RefObjectID ObjectID, quotename(RefSchema) + N'.' + quotename(RefTable) QuotedName
				from #SwapTargetConstraints
				where ConstraintType = 'F'
					and RefObjectID is not null
			) l
		order by l.ObjectID;

	-- 2. Rename source table A -> backup table A_tmp1.
	insert into #SwapScript (PartName, Definition)
		values ('Rename Source', N'exec sys.sp_rename @objname = N''' + replace(@QuotedSource, N'''', N'''''') + N''', @newname = N''' + replace(@BackupTableName, N'''', N'''''') + N''', @objtype = N''OBJECT'';');

	-- 3. Remove all FKs from/to A_tmp1 and drop any outbound FKs on replacement before backup drop.
	insert into #SwapScript (PartName, Definition)
		select	'Drop Old FK',
				N'alter table ' + iif(Kind in ('Outbound', 'Self'), @QuotedBackup, quotename(ParentSchema) + N'.' + quotename(ParentTable))
				+ N' drop constraint ' + quotename(OrigName) + N';'
		from #SwapFKs
		order by Ordinal;

	insert into #SwapScript (PartName, Definition)
		select	'Drop Target FK',
				N'alter table ' + @QuotedTarget + N' drop constraint ' + quotename(ConstraintName) + N';'
		from #SwapTargetConstraints
		where ConstraintType = 'F'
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

	-- 5. Drop replacement defaults and CHECKs so source constraints can be recreated cleanly.
	insert into #SwapScript (PartName, Definition)
		select	'Drop Target Default',
				N'alter table ' + @QuotedTarget + N' drop constraint ' + quotename(ConstraintName) + N';'
		from #SwapTargetConstraints
		where ConstraintType = 'D'
		order by Ordinal;

	insert into #SwapScript (PartName, Definition)
		select	'Drop Target Check',
				N'alter table ' + @QuotedTarget + N' drop constraint ' + quotename(ConstraintName) + N';'
		from #SwapTargetConstraints
		where ConstraintType = 'C'
		order by Ordinal;

	-- 6. Rename replacement table A_tmp -> A.
	insert into #SwapScript (PartName, Definition)
		values ('Rename Target', N'exec sys.sp_rename @objname = N''' + replace(@QuotedTarget, N'''', N'''''') + N''', @newname = N''' + replace(@SourceTable, N'''', N'''''') + N''', @objtype = N''OBJECT'';');

	-- 7. Two-phase rename of all matched PK/UQ/indexes on new A to old A's exact names.
	insert into #SwapScript (PartName, Definition)
		select	'Rename Index Phase 1',
				N'exec sys.sp_rename @objname = N'''
				+ replace(iif(IsConstraint = 1, quotename(@SourceSchema) + N'.' + quotename(TargetIndexName), @QuotedSource + N'.' + quotename(TargetIndexName)), N'''', N'''''')
				+ N''', @newname = N''' + replace(TempRename, N'''', N'''''')
				+ N''', @objtype = N''' + iif(IsConstraint = 1, N'OBJECT', N'INDEX') + N''';'
		from #SwapIndexMap
		where TargetIndexName collate Latin1_General_100_BIN2 <> SourceIndexName collate Latin1_General_100_BIN2
		order by Ordinal;

	insert into #SwapScript (PartName, Definition)
		select	'Rename Index Phase 2',
				N'exec sys.sp_rename @objname = N'''
				+ replace(iif(IsConstraint = 1, quotename(@SourceSchema) + N'.' + quotename(TempRename), @QuotedSource + N'.' + quotename(TempRename)), N'''', N'''''')
				+ N''', @newname = N''' + replace(SourceIndexName, N'''', N'''''')
				+ N''', @objtype = N''' + iif(IsConstraint = 1, N'OBJECT', N'INDEX') + N''';'
		from #SwapIndexMap
		where TargetIndexName collate Latin1_General_100_BIN2 <> SourceIndexName collate Latin1_General_100_BIN2
		order by Ordinal;

	-- 8. Recreate all source default constraints with their original names and expressions.
	insert into #SwapScript (PartName, Definition)
		select	'Add Default',
				N'alter table ' + @QuotedSource + N' add constraint ' + quotename(SourceDefaultName)
				+ N' default ' + SourceDefinition + N' for ' + quotename(ColumnName) + N';'
		from #SwapDefaults
		order by Ordinal;

	-- 9. Recreate CHECK constraints and disabled states.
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

	-- 10. Recreate all FKs (outbound, self, inbound) referencing new A.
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

	-- 11. Revoke staging-only permissions on replacement, restore explicit table ownership, and reapply source permissions before recreating triggers.
	insert into #SwapScript (PartName, Definition)
		select	'Revoke Target Permission',
				N'revoke ' + lower(PermissionName)
				+ N' on object::' + @QuotedSource
				+ isnull(N' (' + quotename(ColumnName) + N')', N'')
				+ N' from ' + quotename(GranteeName) + N' cascade'
				+ iif(IsOwnerGrant = 0 and GrantorName is not null, N' as ' + quotename(GrantorName), N'')
				+ N';'
		from #SwapPermissions
		where Side = 'T'
		order by GrantDepth desc, MinorID desc, Ordinal;

	if isnull(@SourceOwnerID, -1) <> isnull(@TargetOwnerID, -1)
		insert into #SwapScript (PartName, Definition)
			values (
						'Table Ownership',
						N'alter authorization on object::' + @QuotedSource
						+ case
							when @SourceOwnerID is not null then N' to ' + quotename(@SourceOwnerName)
							else N' to schema owner'
						end + N';'
					);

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
				end
				+ iif(IsOwnerGrant = 0 and GrantorName is not null, N' as ' + quotename(GrantorName), N'')
				+ N';'
		from #SwapPermissions
		where Side = 'S'
		order by GrantDepth, MinorID, Ordinal;

	-- 12. Recreate DML triggers with original ANSI_NULLS / QUOTED_IDENTIFIER, target binding, EXECUTE AS principal, disabled state, and order.
	insert into #SwapScript (PartName, Definition)
		select	'Add Trigger',
				N'exec sys.sp_executesql N''set ansi_nulls ' + iif(UsesAnsiNulls = 1, N'on', N'off')
				+ N'; set quoted_identifier ' + iif(UsesQuotedIdentifier = 1, N'on', N'off')
				+ N'; exec(@Def); if not exists (select 1 from sys.triggers where parent_id = object_id(@Src) and name = @TrgName and object_schema_name(object_id) = @TrgSchema) throw 50000, ''''Recreated trigger did not bind to the swapped table; ensure trigger and table names are schema-qualified and not renamed via sp_rename.'''', 1;'
				+ case
					when ExecAsPrincipalID > 0 and ExecAsUser is not null then
						N' if isnull((select execute_as_principal_id from sys.sql_modules where object_id = object_id(@TrgFull)), -999) <> @ExecAsID begin exec(N''''drop trigger '''' + @TrgFull + N'''';''''); execute as user = @ExecAsUser; exec(@Def); revert; if not exists (select 1 from sys.triggers where parent_id = object_id(@Src) and name = @TrgName and object_schema_name(object_id) = @TrgSchema) or isnull((select execute_as_principal_id from sys.sql_modules where object_id = object_id(@TrgFull)), -999) <> @ExecAsID throw 50000, ''''Failed to preserve EXECUTE AS principal on recreated trigger.'''', 1; end;'
					else N''
				end
				+ N''', N''@Def nvarchar(max), @Src nvarchar(520), @TrgSchema sysname, @TrgName sysname'
				+ iif(ExecAsPrincipalID > 0 and ExecAsUser is not null, N', @TrgFull nvarchar(520), @ExecAsID int, @ExecAsUser sysname', N'')
				+ N''', @Def = N''' + replace(Definition, N'''', N'''''')
				+ N''', @Src = N''' + replace(@QuotedSource, N'''', N'''''')
				+ N''', @TrgSchema = N''' + replace(TriggerSchema, N'''', N'''''')
				+ N''', @TrgName = N''' + replace(TriggerName, N'''', N'''''')
				+ case
					when ExecAsPrincipalID > 0 and ExecAsUser is not null then
						N''', @TrgFull = N''' + replace(quotename(TriggerSchema) + N'.' + quotename(TriggerName), N'''', N'''''')
						+ N''', @ExecAsID = ' + cast(ExecAsPrincipalID as nvarchar(20))
						+ N', @ExecAsUser = N''' + replace(ExecAsUser, N'''', N'''''')
					else N''
				end
				+ N''';'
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

	-- 13. Maintain identity seed continuity (handles deleted tail rows, emptied tables, and explicitly reseeded tables).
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
