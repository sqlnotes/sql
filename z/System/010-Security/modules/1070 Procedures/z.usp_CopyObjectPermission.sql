/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/010-Security/modules/1070%20Procedures/z.usp_CopyObjectPermission.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/010-Security/docs/reference/z.usp_CopyObjectPermission.md

Copies object and column permissions (and optionally explicit ownership) from one
schema-scoped object to another within @DatabaseName or across databases to
@TargetDatabaseName in either additive merge mode (@ReplaceExisting = 0, with DENY
taking precedence) or exact replace mode (@ReplaceExisting = 1).
*/
create or alter procedure z.usp_CopyObjectPermission
(
	@SourceObject nvarchar(max),
	@TargetObject nvarchar(max) = null,
	@ReplaceExisting bit = 0,
	@CopyOwnership bit = null,
	@ShowPlan tinyint = 0,
	@DatabaseName nvarchar(max) = null,
	@TargetDatabaseName nvarchar(max) = null,
	@PlanJson nvarchar(max) = null output
)
as
begin
	set nocount on;
	declare	@IsReplace bit = isnull(@ReplaceExisting, 0),
			@PlanMode tinyint = isnull(@ShowPlan, 0);
	declare	@ShouldCopyOwnership bit = isnull(@CopyOwnership, @IsReplace);

	if @PlanMode not in (0, 1, 2)
		throw 50000, '@ShowPlan must be 0, 1, or 2.', 1;

	declare	@SourceDatabase sysname = z.fn_ResolveDatabaseName(@DatabaseName);
	if @SourceDatabase is null
		throw 50000, '@DatabaseName must identify an existing online accessible database.', 1;

	declare	@ExecTargetDatabase sysname = @SourceDatabase;
	if @TargetDatabaseName is not null
	begin
		select	@ExecTargetDatabase = z.fn_ResolveDatabaseName(@TargetDatabaseName);
		if @ExecTargetDatabase is null
			throw 50000, '@TargetDatabaseName must identify an existing online accessible database.', 1;
	end;

	declare	@IsCrossDb bit = iif(db_id(@SourceDatabase) <> db_id(@ExecTargetDatabase), 1, 0),
			@SourceExecutor nvarchar(300) = quotename(@SourceDatabase) + N'.sys.sp_executesql',
			@TargetExecutor nvarchar(300) = quotename(@ExecTargetDatabase) + N'.sys.sp_executesql';

	if nullif(trim(@SourceObject), N'') is null
		or parsename(@SourceObject, 1) is null
		or parsename(@SourceObject, 3) is not null
		or parsename(@SourceObject, 4) is not null
		throw 50000, '@SourceObject must identify an existing schema-scoped object in the target database.', 1;

	if @IsCrossDb = 1 and @TargetObject is null
		select	@TargetObject = @SourceObject;

	if nullif(trim(@TargetObject), N'') is null
		or parsename(@TargetObject, 1) is null
		or parsename(@TargetObject, 3) is not null
		or parsename(@TargetObject, 4) is not null
		throw 50000, '@TargetObject must identify an existing schema-scoped object in the target database.', 1;

	declare	@SourceObjectID int, @SourceSchema nvarchar(128), @SourceOwnerID int, @SourceOwnerName nvarchar(128), @SourceSchemaOwnerID int,
			@TargetObjectID int, @TargetSchema nvarchar(128), @TargetName nvarchar(128), @TargetOwnerID int, @TargetOwnerName nvarchar(128), @TargetSchemaOwnerID int, @TargetSchemaOwnerName nvarchar(128);

	exec @SourceExecutor	N'
select	@SourceObjectID = o.object_id,
		@SourceSchema = s.name,
		@SourceOwnerID = o.principal_id,
		@SourceOwnerName = case when o.principal_id is not null then user_name(o.principal_id) end,
		@SourceSchemaOwnerID = s.principal_id
from sys.objects o
	inner join sys.schemas s on s.schema_id = o.schema_id
where o.object_id = object_id(@SourceObject)
	and o.parent_object_id = 0
	and o.type not in (''S'', ''IT'');',
							N'@SourceObject nvarchar(max), @SourceObjectID int output, @SourceSchema nvarchar(128) output, @SourceOwnerID int output, @SourceOwnerName nvarchar(128) output, @SourceSchemaOwnerID int output',
							@SourceObject = @SourceObject,
							@SourceObjectID = @SourceObjectID output,
							@SourceSchema = @SourceSchema output,
							@SourceOwnerID = @SourceOwnerID output,
							@SourceOwnerName = @SourceOwnerName output,
							@SourceSchemaOwnerID = @SourceSchemaOwnerID output;

	if @SourceObjectID is null
		throw 50000, '@SourceObject must identify an existing schema-scoped object in the target database.', 1;

	exec @TargetExecutor	N'
select	@TargetObjectID = o.object_id,
		@TargetSchema = s.name,
		@TargetName = o.name,
		@TargetOwnerID = o.principal_id,
		@TargetOwnerName = case when o.principal_id is not null then user_name(o.principal_id) end,
		@TargetSchemaOwnerID = s.principal_id,
		@TargetSchemaOwnerName = user_name(s.principal_id)
from sys.objects o
	inner join sys.schemas s on s.schema_id = o.schema_id
where o.object_id = object_id(@TargetObject)
	and o.parent_object_id = 0
	and o.type not in (''S'', ''IT'');',
							N'@TargetObject nvarchar(max), @TargetObjectID int output, @TargetSchema nvarchar(128) output, @TargetName nvarchar(128) output, @TargetOwnerID int output, @TargetOwnerName nvarchar(128) output, @TargetSchemaOwnerID int output, @TargetSchemaOwnerName nvarchar(128) output',
							@TargetObject = @TargetObject,
							@TargetObjectID = @TargetObjectID output,
							@TargetSchema = @TargetSchema output,
							@TargetName = @TargetName output,
							@TargetOwnerID = @TargetOwnerID output,
							@TargetOwnerName = @TargetOwnerName output,
							@TargetSchemaOwnerID = @TargetSchemaOwnerID output,
							@TargetSchemaOwnerName = @TargetSchemaOwnerName output;

	if @TargetObjectID is null
	begin
		if @IsCrossDb = 0 or @PlanMode = 0
			throw 50000, '@TargetObject must identify an existing schema-scoped object in the target database.', 1;
		select	@TargetSchema = isnull(parsename(@TargetObject, 2), N'dbo'),
				@TargetName = parsename(@TargetObject, 1);
	end;

	create table #PermScript (Ordinal int identity(1, 1) not null primary key, PartName varchar(40) not null, Definition nvarchar(max) not null);

	if @IsCrossDb = 0 and @SourceObjectID = @TargetObjectID
	begin
		if @PlanMode in (1, 2)
		begin
			select	@PlanJson = N'[]';
			if @PlanMode = 1
				select	Ordinal, PartName, Definition
				from #PermScript
				order by Ordinal;
		end;
		return;
	end;

	declare	@QuotedTarget nvarchar(520) = quotename(@TargetSchema) + N'.' + quotename(@TargetName);

	create table #ObjPermissions (Ordinal int identity(1, 1) not null primary key, Side char(1) not null, StateDesc nvarchar(60) not null, PermissionName nvarchar(128) not null, GranteePrincipalID int not null, GranteeName nvarchar(128) not null, GrantorPrincipalID int not null, GrantorName nvarchar(128), IsOwnerGrant bit not null, ColumnName nvarchar(128), GrantDepth int not null, MinorID int not null);

	if @IsCrossDb = 0
	begin
		declare	@MetadataSQL nvarchar(max) = N'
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
			iif(p.grantor_principal_id = isnull(o.principal_id, s.principal_id), 1, 0) IsOwnerGrant
	from (values
			(''S'', @SourceObjectID),
			(''T'', @TargetObjectID)
		 ) x(Side, ObjectID)
		inner join sys.objects o on o.object_id = x.ObjectID
		inner join sys.schemas s on s.schema_id = o.schema_id
		inner join sys.database_permissions p on p.class = 1 and p.major_id = x.ObjectID
	where p.state_desc in (''GRANT'', ''GRANT_WITH_GRANT_OPTION'', ''DENY'', ''REVOKE'')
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
			and (c.PermissionName = p.PermissionName or p.PermissionName = N''CONTROL'')
			and c.GrantorPrincipalID = p.GranteePrincipalID
			and c.IsOwnerGrant = 0
			and (c.minor_id = p.minor_id or p.minor_id = 0)
	where (p.StateDesc = ''GRANT_WITH_GRANT_OPTION'' or (p.PermissionName = N''CONTROL'' and p.StateDesc = ''GRANT''))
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
insert into #ObjPermissions(
								Side, StateDesc, PermissionName, GranteePrincipalID, GranteeName,
								GrantorPrincipalID, GrantorName, IsOwnerGrant, ColumnName, GrantDepth, MinorID
							)
	select	r.Side,
			r.StateDesc,
			r.PermissionName,
			r.GranteePrincipalID,
			r.GranteeName,
			r.GrantorPrincipalID,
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
		r.PermissionName;';

		exec @SourceExecutor	@MetadataSQL,
								N'@SourceObjectID int, @TargetObjectID int',
								@SourceObjectID = @SourceObjectID, @TargetObjectID = @TargetObjectID;
	end
	else
	begin
		declare	@SideSQL nvarchar(max) = N'
;with RawPerms as
(
	select	p.major_id,
			p.minor_id,
			p.permission_name PermissionName,
			p.state_desc StateDesc,
			p.grantor_principal_id GrantorPrincipalID,
			p.grantee_principal_id GranteePrincipalID,
			user_name(p.grantor_principal_id) GrantorName,
			user_name(p.grantee_principal_id) GranteeName,
			case when p.minor_id > 0 then col_name(p.major_id, p.minor_id) end ColumnName,
			iif(p.grantor_principal_id = isnull(o.principal_id, s.principal_id), 1, 0) IsOwnerGrant
	from sys.objects o
		inner join sys.schemas s on s.schema_id = o.schema_id
		inner join sys.database_permissions p on p.class = 1 and p.major_id = o.object_id
	where o.object_id = @ObjID
		and p.state_desc in (''GRANT'', ''GRANT_WITH_GRANT_OPTION'', ''DENY'', ''REVOKE'')
),
GrantChain as
(
	select	r.major_id, r.minor_id, r.PermissionName, r.StateDesc, r.GrantorPrincipalID, r.GranteePrincipalID,
			0 Depth,
			cast(N'','' + cast(r.GrantorPrincipalID as nvarchar(20)) + N'','' + cast(r.GranteePrincipalID as nvarchar(20)) + N'','' as nvarchar(max)) Visited
	from RawPerms r
	where r.IsOwnerGrant = 1
	union all
	select	c.major_id, c.minor_id, c.PermissionName, c.StateDesc, c.GrantorPrincipalID, c.GranteePrincipalID,
			p.Depth + 1,
			p.Visited + cast(c.GranteePrincipalID as nvarchar(20)) + N'',''
	from GrantChain p
		inner join RawPerms c on c.major_id = p.major_id
			and (c.PermissionName = p.PermissionName or p.PermissionName = N''CONTROL'')
			and c.GrantorPrincipalID = p.GranteePrincipalID
			and c.IsOwnerGrant = 0
			and (c.minor_id = p.minor_id or p.minor_id = 0)
	where (p.StateDesc = ''GRANT_WITH_GRANT_OPTION'' or (p.PermissionName = N''CONTROL'' and p.StateDesc = ''GRANT''))
		and p.Depth < 32
		and charindex(N'','' + cast(c.GranteePrincipalID as nvarchar(20)) + N'','', p.Visited) = 0
),
PermDepth as
(
	select	major_id, minor_id, PermissionName, GrantorPrincipalID, GranteePrincipalID, min(Depth) GrantDepth
	from GrantChain
	group by major_id, minor_id, PermissionName, GrantorPrincipalID, GranteePrincipalID
)
insert into #ObjPermissions(
								Side, StateDesc, PermissionName, GranteePrincipalID, GranteeName,
								GrantorPrincipalID, GrantorName, IsOwnerGrant, ColumnName, GrantDepth, MinorID
							)
	select	@Side,
			r.StateDesc,
			r.PermissionName,
			r.GranteePrincipalID,
			r.GranteeName,
			r.GrantorPrincipalID,
			r.GrantorName,
			r.IsOwnerGrant,
			r.ColumnName,
			isnull(d.GrantDepth, 999),
			r.minor_id
	from RawPerms r
		left join PermDepth d on d.major_id = r.major_id
			and d.minor_id = r.minor_id
			and d.PermissionName = r.PermissionName
			and d.GrantorPrincipalID = r.GrantorPrincipalID
			and d.GranteePrincipalID = r.GranteePrincipalID
	order by isnull(d.GrantDepth, 999),
		r.minor_id,
		case r.StateDesc when ''GRANT_WITH_GRANT_OPTION'' then 1 when ''GRANT'' then 2 when ''DENY'' then 3 else 4 end,
		r.GranteeName,
		r.GrantorName,
		r.PermissionName;';

		exec @SourceExecutor	@SideSQL,
								N'@ObjID int, @Side char(1)',
								@ObjID = @SourceObjectID,
								@Side = 'S';

		if @TargetObjectID is not null
			exec @TargetExecutor	@SideSQL,
									N'@ObjID int, @Side char(1)',
									@ObjID = @TargetObjectID,
									@Side = 'T';

		-- Canonicalize source principal names into target database principal IDs under target DB collation.
		declare	@ResolvePrincipalsSQL nvarchar(max) = N'
create table #UnmatchedNames (Name nvarchar(128) collate database_default not null primary key, SynthID int not null);

;with Names as
(
	select	@SourceOwnerName collate database_default Name
	where @SourceOwnerName is not null
	union
	select	GranteeName collate database_default
	from #ObjPermissions
	where Side = ''S''
		and GranteeName is not null
	union
	select	GrantorName collate database_default
	from #ObjPermissions
	where Side = ''S''
		and GrantorName is not null
)
insert into #UnmatchedNames (Name, SynthID)
	select	n.Name,
			-row_number() over (order by n.Name)
	from Names n
		left join sys.database_principals dp on dp.name = n.Name
	where dp.principal_id is null;

if @SourceOwnerName is not null
	select	@SourceOwnerID = isnull(dp.principal_id, un.SynthID),
			@SourceOwnerName = isnull(dp.name, @SourceOwnerName)
	from (values (@SourceOwnerName collate database_default)) v(Name)
		left join sys.database_principals dp on dp.name = v.Name
		left join #UnmatchedNames un on un.Name = v.Name;

if @TargetObjectID is null
	select	@TargetSchemaOwnerID = isnull((select principal_id from sys.schemas where name = @TargetSchema collate database_default), 1);

update p
	set GranteePrincipalID = isnull(gdp.principal_id, gun.SynthID),
		GranteeName = isnull(gdp.name, p.GranteeName collate database_default),
		GrantorPrincipalID = isnull(rdp.principal_id, isnull(run.SynthID, 0)),
		GrantorName = isnull(rdp.name, p.GrantorName collate database_default),
		ColumnName = isnull(tc.name, p.ColumnName collate database_default)
from #ObjPermissions p
	left join sys.database_principals gdp on gdp.name = p.GranteeName collate database_default
	left join #UnmatchedNames gun on gun.Name = p.GranteeName collate database_default
	left join sys.database_principals rdp on rdp.name = p.GrantorName collate database_default
	left join #UnmatchedNames run on run.Name = p.GrantorName collate database_default
	left join sys.columns tc on @TargetObjectID is not null and tc.object_id = @TargetObjectID and p.ColumnName is not null and tc.name = p.ColumnName collate database_default
where p.Side = ''S'';';

		exec @TargetExecutor	@ResolvePrincipalsSQL,
								N'@TargetObjectID int, @TargetSchema nvarchar(128), @SourceOwnerID int output, @SourceOwnerName nvarchar(128) output, @TargetSchemaOwnerID int output',
								@TargetObjectID = @TargetObjectID,
								@TargetSchema = @TargetSchema,
								@SourceOwnerID = @SourceOwnerID output,
								@SourceOwnerName = @SourceOwnerName output,
								@TargetSchemaOwnerID = @TargetSchemaOwnerID output;
	end;

	declare	@WillChangeOwnership bit = case
											when @ShouldCopyOwnership = 0 then 0
											when @TargetObjectID is null then iif(@SourceOwnerID is not null, 1, 0)
											when (@SourceOwnerID is null and @TargetOwnerID is not null)
												or (@SourceOwnerID is not null and @TargetOwnerID is null)
												or (@SourceOwnerID <> @TargetOwnerID) then 1
											else 0
									   end;
	declare	@NewTargetEffectiveOwnerID int = case
												when @WillChangeOwnership = 1 then isnull(@SourceOwnerID, @TargetSchemaOwnerID)
												else isnull(@TargetOwnerID, @TargetSchemaOwnerID)
											end;

	if @IsReplace = 1
	begin
		insert into #PermScript (PartName, Definition)
			select	'Revoke Target Permission',
					N'revoke ' + lower(PermissionName)
					+ N' on object::' + @QuotedTarget
					+ isnull(N' (' + quotename(ColumnName) + N')', N'')
					+ N' from ' + quotename(GranteeName) + N' cascade'
					+ iif(IsOwnerGrant = 0 and GrantorName is not null, N' as ' + quotename(GrantorName), N'')
					+ N';'
			from #ObjPermissions
			where Side = 'T'
				and StateDesc in ('GRANT', 'GRANT_WITH_GRANT_OPTION', 'DENY')
			order by GrantDepth desc, MinorID desc, Ordinal;

		if @WillChangeOwnership = 1
			insert into #PermScript (PartName, Definition)
				values (
							'Object Ownership',
							N'alter authorization on object::' + @QuotedTarget
							+ case
								when @SourceOwnerID is not null then N' to ' + quotename(@SourceOwnerName)
								else N' to schema owner'
							end + N';'
						);

		;with DedupSource as
		(
			select	*,
					row_number() over (
						partition by GranteePrincipalID, iif(IsOwnerGrant = 1 or GrantorPrincipalID = @NewTargetEffectiveOwnerID, 0, GrantorPrincipalID), PermissionName, isnull(ColumnName, N'') collate Latin1_General_100_BIN2
						order by case StateDesc when 'DENY' then 1 when 'GRANT_WITH_GRANT_OPTION' then 2 when 'GRANT' then 3 else 4 end, GrantDepth, Ordinal
					) rn
			from #ObjPermissions
			where Side = 'S'
				and GranteePrincipalID <> @NewTargetEffectiveOwnerID
		)
		insert into #PermScript (PartName, Definition)
			select	'Permission',
					case StateDesc
						when 'DENY' then N'deny '
						when 'REVOKE' then N'revoke '
						else N'grant '
					end
					+ lower(PermissionName)
					+ N' on object::' + @QuotedTarget
					+ isnull(N' (' + quotename(ColumnName) + N')', N'')
					+ iif(StateDesc = 'REVOKE', N' from ', N' to ') + quotename(GranteeName)
					+ case StateDesc
						when 'GRANT_WITH_GRANT_OPTION' then N' with grant option'
						when 'REVOKE' then N' cascade'
						when 'DENY' then N' cascade'
						else N''
					end
					+ iif(IsOwnerGrant = 0 and GrantorPrincipalID <> @NewTargetEffectiveOwnerID and GrantorName is not null, N' as ' + quotename(GrantorName), N'')
					+ N';'
			from DedupSource
			where rn = 1
			order by GrantDepth,
				MinorID,
				case StateDesc when 'GRANT_WITH_GRANT_OPTION' then 1 when 'GRANT' then 2 when 'DENY' then 3 else 4 end,
				Ordinal;
	end
	else
	begin
		if @WillChangeOwnership = 1
			insert into #PermScript (PartName, Definition)
				values (
							'Object Ownership',
							N'alter authorization on object::' + @QuotedTarget
							+ case
								when @SourceOwnerID is not null then N' to ' + quotename(@SourceOwnerName)
								else N' to schema owner'
							end + N';'
						);

		create table #MergedPerms(
									GranteePrincipalID int not null, GranteeName nvarchar(128) not null, EffectiveGrantorID int not null, EffectiveGrantorName nvarchar(128),
									PermissionName nvarchar(128) not null, ColumnName nvarchar(128), ColumnKey nvarchar(128) not null, TargetState nvarchar(60),
									SourceState nvarchar(60), MergedState nvarchar(60) not null, ObjMergedState nvarchar(60), GrantDepth int not null
								);

		;with Normalized as
		(
			select	Side,
					GranteePrincipalID,
					GranteeName,
					iif(IsOwnerGrant = 1 or GrantorPrincipalID = @NewTargetEffectiveOwnerID, 0, GrantorPrincipalID) EffectiveGrantorID,
					case when IsOwnerGrant = 1 or GrantorPrincipalID = @NewTargetEffectiveOwnerID then null else GrantorName end EffectiveGrantorName,
					PermissionName,
					ColumnName,
					isnull(ColumnName, N'') ColumnKey,
					StateDesc
			from #ObjPermissions
			where GranteePrincipalID <> @NewTargetEffectiveOwnerID
		),
		Combined as
		(
			select	GranteePrincipalID,
					max(GranteeName) GranteeName,
					EffectiveGrantorID,
					max(EffectiveGrantorName) EffectiveGrantorName,
					PermissionName,
					max(ColumnName) ColumnName,
					ColumnKey collate Latin1_General_100_BIN2 ColumnKey,
					case
						when max(iif(Side = 'T' and StateDesc = 'DENY', 1, 0)) = 1 then N'DENY'
						when max(iif(Side = 'T' and StateDesc = 'GRANT_WITH_GRANT_OPTION', 1, 0)) = 1 then N'GRANT_WITH_GRANT_OPTION'
						when max(iif(Side = 'T' and StateDesc = 'GRANT', 1, 0)) = 1 then N'GRANT'
						when max(iif(Side = 'T' and StateDesc = 'REVOKE', 1, 0)) = 1 then N'REVOKE'
					end TargetState,
					case
						when max(iif(Side = 'S' and StateDesc = 'DENY', 1, 0)) = 1 then N'DENY'
						when max(iif(Side = 'S' and StateDesc = 'GRANT_WITH_GRANT_OPTION', 1, 0)) = 1 then N'GRANT_WITH_GRANT_OPTION'
						when max(iif(Side = 'S' and StateDesc = 'GRANT', 1, 0)) = 1 then N'GRANT'
						when max(iif(Side = 'S' and StateDesc = 'REVOKE', 1, 0)) = 1 then N'REVOKE'
					end SourceState
			from Normalized
			group by GranteePrincipalID, EffectiveGrantorID, PermissionName, ColumnKey collate Latin1_General_100_BIN2
		),
		ObjLevel as
		(
			select	GranteePrincipalID,
					EffectiveGrantorID,
					PermissionName,
					iif(TargetState in (N'GRANT', N'GRANT_WITH_GRANT_OPTION'), 1, 0) TargetHasObjGrant,
					iif(SourceState in (N'GRANT', N'GRANT_WITH_GRANT_OPTION'), 1, 0) SourceHasObjGrant,
					case
						when TargetState = N'DENY' or SourceState = N'DENY' then N'DENY'
						when TargetState = N'GRANT_WITH_GRANT_OPTION' or SourceState = N'GRANT_WITH_GRANT_OPTION' then N'GRANT_WITH_GRANT_OPTION'
						when TargetState = N'GRANT' or SourceState = N'GRANT' then N'GRANT'
					end ObjMergedState
			from Combined
			where ColumnKey = N''
		),
		Resolved as
		(
			select	c.GranteePrincipalID,
					c.GranteeName,
					c.EffectiveGrantorID,
					c.EffectiveGrantorName,
					c.PermissionName,
					c.ColumnName,
					c.ColumnKey,
					c.TargetState,
					c.SourceState,
					o.ObjMergedState,
					case
						when c.TargetState = N'DENY' or c.SourceState = N'DENY' then N'DENY'
						when c.TargetState = N'GRANT_WITH_GRANT_OPTION' or c.SourceState = N'GRANT_WITH_GRANT_OPTION' then N'GRANT_WITH_GRANT_OPTION'
						when c.TargetState = N'GRANT' or c.SourceState = N'GRANT' then N'GRANT'
						when c.ColumnKey <> N'' and c.TargetState = N'REVOKE' and c.SourceState = N'REVOKE' then N'REVOKE'
						when c.ColumnKey <> N'' and c.TargetState = N'REVOKE' and c.SourceState is null and isnull(o.SourceHasObjGrant, 0) = 1 then N'CLEAR_REVOKE'
						when c.ColumnKey <> N'' and c.TargetState = N'REVOKE' and c.SourceState is null then N'REVOKE'
						when c.ColumnKey <> N'' and c.TargetState is null and c.SourceState = N'REVOKE' and isnull(o.TargetHasObjGrant, 0) = 0 then N'REVOKE'
					end MergedState
			from Combined c
				left join ObjLevel o on o.GranteePrincipalID = c.GranteePrincipalID
					and o.EffectiveGrantorID = c.EffectiveGrantorID
					and o.PermissionName = c.PermissionName
		)
		insert into #MergedPerms(
									GranteePrincipalID, GranteeName, EffectiveGrantorID, EffectiveGrantorName,
									PermissionName, ColumnName, ColumnKey, TargetState,
									SourceState, MergedState, ObjMergedState, GrantDepth
								)
			select	GranteePrincipalID, GranteeName, EffectiveGrantorID, EffectiveGrantorName,
					PermissionName, ColumnName, ColumnKey, TargetState,
					SourceState, MergedState, ObjMergedState, 999
			from Resolved
			where MergedState is not null;

		;with GrantChain as
		(
			select	m.GranteePrincipalID, m.EffectiveGrantorID, m.PermissionName,
					m.ColumnKey collate Latin1_General_100_BIN2 ColumnKey,
					m.MergedState,
					0 Depth,
					cast(N',0,' + cast(m.GranteePrincipalID as nvarchar(20)) + N',' as nvarchar(max)) Visited
			from #MergedPerms m
			where m.EffectiveGrantorID = 0
			union all
			select	c.GranteePrincipalID, c.EffectiveGrantorID, c.PermissionName,
					c.ColumnKey collate Latin1_General_100_BIN2 ColumnKey,
					c.MergedState,
					p.Depth + 1,
					p.Visited + cast(c.GranteePrincipalID as nvarchar(20)) + N','
			from GrantChain p
				inner join #MergedPerms c on (c.PermissionName = p.PermissionName or p.PermissionName = N'CONTROL')
					and c.EffectiveGrantorID = p.GranteePrincipalID
					and c.EffectiveGrantorID <> 0
					and (c.ColumnKey collate Latin1_General_100_BIN2 = p.ColumnKey collate Latin1_General_100_BIN2 or p.ColumnKey = N'')
			where (p.MergedState = N'GRANT_WITH_GRANT_OPTION' or (p.PermissionName = N'CONTROL' and p.MergedState = N'GRANT'))
				and p.Depth < 32
				and charindex(N',' + cast(c.GranteePrincipalID as nvarchar(20)) + N',', p.Visited) = 0
		),
		PermDepth as
		(
			select	GranteePrincipalID, EffectiveGrantorID, PermissionName,
					ColumnKey collate Latin1_General_100_BIN2 ColumnKey,
					min(Depth) GrantDepth
			from GrantChain
			group by GranteePrincipalID, EffectiveGrantorID, PermissionName, ColumnKey collate Latin1_General_100_BIN2
		)
		update m
			set GrantDepth = d.GrantDepth
		from #MergedPerms m
			inner join PermDepth d on d.GranteePrincipalID = m.GranteePrincipalID
				and d.EffectiveGrantorID = m.EffectiveGrantorID
				and d.PermissionName = m.PermissionName
				and d.ColumnKey collate Latin1_General_100_BIN2 = m.ColumnKey collate Latin1_General_100_BIN2;

		insert into #PermScript (PartName, Definition)
			select	'Permission',
					case MergedState
						when N'DENY' then N'deny '
						when N'REVOKE' then N'revoke '
						else N'grant '
					end
					+ lower(PermissionName)
					+ N' on object::' + @QuotedTarget
					+ isnull(N' (' + quotename(ColumnName) + N')', N'')
					+ iif(MergedState = N'REVOKE', N' from ', N' to ') + quotename(GranteeName)
					+ case
						when MergedState = N'GRANT_WITH_GRANT_OPTION' then N' with grant option'
						when MergedState = N'CLEAR_REVOKE' and ObjMergedState = N'GRANT_WITH_GRANT_OPTION' then N' with grant option'
						when MergedState = N'REVOKE' then N' cascade'
						when MergedState = N'DENY' then N' cascade'
						else N''
					end
					+ iif(EffectiveGrantorID <> 0 and EffectiveGrantorName is not null, N' as ' + quotename(EffectiveGrantorName), N'')
					+ N';'
			from #MergedPerms
			where (
					@WillChangeOwnership = 1
					and MergedState in (N'GRANT_WITH_GRANT_OPTION', N'GRANT', N'DENY', N'REVOKE')
				)
				or (
					@WillChangeOwnership = 0
					and (
							(MergedState = N'DENY' and isnull(TargetState, N'') <> N'DENY')
							or (MergedState = N'GRANT_WITH_GRANT_OPTION' and isnull(TargetState, N'') <> N'GRANT_WITH_GRANT_OPTION')
							or (MergedState = N'GRANT' and TargetState is null)
							or (MergedState = N'REVOKE' and TargetState is null)
							or MergedState = N'CLEAR_REVOKE'
						)
				)
			order by GrantDepth,
				iif(ColumnKey = N'', 0, 1),
				case MergedState when N'GRANT_WITH_GRANT_OPTION' then 1 when N'GRANT' then 2 when N'CLEAR_REVOKE' then 2 when N'DENY' then 3 else 4 end,
				GranteePrincipalID,
				EffectiveGrantorID,
				PermissionName,
				ColumnKey collate Latin1_General_100_BIN2;
	end;

	if @PlanMode in (1, 2)
	begin
		select	@PlanJson = isnull((
										select	Ordinal, PartName, Definition
										from #PermScript
										order by Ordinal
										for json path
									), N'[]');
		if @PlanMode = 1
			select	Ordinal, PartName, Definition
			from #PermScript
			order by Ordinal;
		return;
	end;

	if not exists (select 1 from #PermScript)
		return;

	declare	@SQL nvarchar(max);
	declare cPermSteps cursor local static forward_only read_only for
		select	Definition
		from #PermScript
		order by Ordinal;
	open cPermSteps;
	fetch next from cPermSteps into @SQL;
	while @@fetch_status = 0
	begin
		exec @TargetExecutor @SQL;
		fetch next from cPermSteps into @SQL;
	end;
	close cPermSteps;
	deallocate cPermSteps;
end
go
