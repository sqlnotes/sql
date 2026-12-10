/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/010-Security/modules/1070%20Procedures/z.usp_CopyObjectPermission.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/010-Security/docs/reference/z.usp_CopyObjectPermission.md

Copies object and column permissions (and optionally explicit ownership) from one
schema-scoped object to another in either additive merge mode (@ReplaceExisting = 0,
with DENY taking precedence) or exact replace mode (@ReplaceExisting = 1).
*/
create or alter procedure z.usp_CopyObjectPermission
(
	@SourceObject nvarchar(max),
	@TargetObject nvarchar(max),
	@ReplaceExisting bit = 0,
	@CopyOwnership bit = null,
	@ShowPlan bit = 0,
	@DatabaseName nvarchar(max) = null
)
as
begin
	set nocount on;
	declare	@IsReplace bit = isnull(@ReplaceExisting, 0),
			@IsShowPlan bit = isnull(@ShowPlan, 0);
	declare	@ShouldCopyOwnership bit = isnull(@CopyOwnership, @IsReplace);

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

	if nullif(trim(@SourceObject), N'') is null
		or parsename(@SourceObject, 3) is not null
		or parsename(@SourceObject, 4) is not null
		throw 50000, '@SourceObject must identify an existing schema-scoped object in the target database.', 1;
	if nullif(trim(@TargetObject), N'') is null
		or parsename(@TargetObject, 3) is not null
		or parsename(@TargetObject, 4) is not null
		throw 50000, '@TargetObject must identify an existing schema-scoped object in the target database.', 1;

	declare	@DatabaseExecutor nvarchar(300) = quotename(@TargetDatabase) + N'.sys.sp_executesql';

	declare	@SourceObjectID int, @SourceOwnerID int, @SourceOwnerName nvarchar(128), @SourceSchemaOwnerID int,
			@TargetObjectID int, @TargetSchema sysname, @TargetName sysname, @TargetOwnerID int, @TargetSchemaOwnerID int;

	declare	@ResolveSQL nvarchar(max) = N'
select	@SourceObjectID = o.object_id,
		@SourceOwnerID = o.principal_id,
		@SourceOwnerName = case when o.principal_id is not null then user_name(o.principal_id) end,
		@SourceSchemaOwnerID = s.principal_id
from sys.objects o
	inner join sys.schemas s on s.schema_id = o.schema_id
where o.object_id = object_id(@SourceObject)
	and o.parent_object_id = 0
	and o.type not in (''S'', ''IT'');

select	@TargetObjectID = o.object_id,
		@TargetSchema = s.name,
		@TargetName = o.name,
		@TargetOwnerID = o.principal_id,
		@TargetSchemaOwnerID = s.principal_id
from sys.objects o
	inner join sys.schemas s on s.schema_id = o.schema_id
where o.object_id = object_id(@TargetObject)
	and o.parent_object_id = 0
	and o.type not in (''S'', ''IT'');';

	exec @DatabaseExecutor	@ResolveSQL,
							N'@SourceObject nvarchar(max), @TargetObject nvarchar(max), @SourceObjectID int output, @SourceOwnerID int output, @SourceOwnerName nvarchar(128) output, @SourceSchemaOwnerID int output, @TargetObjectID int output, @TargetSchema sysname output, @TargetName sysname output, @TargetOwnerID int output, @TargetSchemaOwnerID int output',
							@SourceObject = @SourceObject, @TargetObject = @TargetObject,
							@SourceObjectID = @SourceObjectID output, @SourceOwnerID = @SourceOwnerID output,
							@SourceOwnerName = @SourceOwnerName output, @SourceSchemaOwnerID = @SourceSchemaOwnerID output,
							@TargetObjectID = @TargetObjectID output, @TargetSchema = @TargetSchema output,
							@TargetName = @TargetName output, @TargetOwnerID = @TargetOwnerID output,
							@TargetSchemaOwnerID = @TargetSchemaOwnerID output;

	if @SourceObjectID is null
		throw 50000, '@SourceObject must identify an existing schema-scoped object in the target database.', 1;
	if @TargetObjectID is null
		throw 50000, '@TargetObject must identify an existing schema-scoped object in the target database.', 1;

	create table #PermScript (Ordinal int identity(1, 1) not null primary key, PartName varchar(40) not null, Definition nvarchar(max) not null);

	if @SourceObjectID = @TargetObjectID
	begin
		if @IsShowPlan = 1
			select	Ordinal, PartName, Definition
			from #PermScript
			order by Ordinal;
		return;
	end;

	declare	@QuotedTarget nvarchar(520) = quotename(@TargetSchema) + N'.' + quotename(@TargetName),
			@WillChangeOwnership bit = iif(@ShouldCopyOwnership = 1 and isnull(@SourceOwnerID, -1) <> isnull(@TargetOwnerID, -1), 1, 0);
	declare	@NewTargetEffectiveOwnerID int = case
												when @WillChangeOwnership = 1 then isnull(@SourceOwnerID, @TargetSchemaOwnerID)
												else isnull(@TargetOwnerID, @TargetSchemaOwnerID)
											end;

	create table #ObjPermissions (Ordinal int identity(1, 1) not null primary key, Side char(1) not null, StateDesc nvarchar(60) not null, PermissionName nvarchar(128) not null, GranteePrincipalID int not null, GranteeName nvarchar(128) not null, GrantorPrincipalID int not null, GrantorName nvarchar(128), IsOwnerGrant bit not null, ColumnName nvarchar(128), GrantDepth int not null, MinorID int not null);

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

	exec @DatabaseExecutor	@MetadataSQL,
							N'@SourceObjectID int, @TargetObjectID int',
							@SourceObjectID = @SourceObjectID, @TargetObjectID = @TargetObjectID;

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
						else N''
					end
					+ iif(IsOwnerGrant = 0 and GrantorPrincipalID <> @NewTargetEffectiveOwnerID and GrantorName is not null, N' as ' + quotename(GrantorName), N'')
					+ N';'
			from #ObjPermissions
			where Side = 'S'
				and GranteePrincipalID <> @NewTargetEffectiveOwnerID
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
				inner join #MergedPerms c on c.PermissionName = p.PermissionName
					and c.EffectiveGrantorID = p.GranteePrincipalID
					and c.EffectiveGrantorID > 0
					and (c.ColumnKey collate Latin1_General_100_BIN2 = p.ColumnKey collate Latin1_General_100_BIN2 or p.ColumnKey = N'')
			where p.MergedState = N'GRANT_WITH_GRANT_OPTION'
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
						when MergedState = N'DENY' and @WillChangeOwnership = 0 and TargetState = N'GRANT_WITH_GRANT_OPTION' then N' cascade'
						else N''
					end
					+ iif(EffectiveGrantorID > 0 and EffectiveGrantorName is not null, N' as ' + quotename(EffectiveGrantorName), N'')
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

	if @IsShowPlan = 1
	begin
		select	Ordinal, PartName, Definition
		from #PermScript
		order by Ordinal;
		return;
	end;

	if not exists (select 1 from #PermScript)
		return;

	declare	@SQL nvarchar(max);
	declare cPermSteps cursor local static forward_only for
		select	Definition
		from #PermScript
		order by Ordinal;
	open cPermSteps;
	fetch next from cPermSteps into @SQL;
	while @@fetch_status = 0
	begin
		exec @DatabaseExecutor @SQL;
		fetch next from cPermSteps into @SQL;
	end;
	close cPermSteps;
	deallocate cPermSteps;
end
go
