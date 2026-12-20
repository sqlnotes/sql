/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/010-Security/modules/1010%20Functions/z.fn_BuildQueryCopyUserPermission.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/010-Security/docs/reference/z.fn_BuildQueryCopyUserPermission.md

Generates SQL to copy visible database permissions and role memberships.
*/
create or alter function z.fn_BuildQueryCopyUserPermission
(
	@SourceUser nvarchar(258) = null,
	@TargetUser nvarchar(258) = null
)
returns @ret table (Ordinal int identity(1, 1), Type varchar(100), SQL nvarchar(max))
as
begin
	declare	@CleanSource nvarchar(128) = case
											when @SourceUser is not null and left(trim(@SourceUser), 1) = N'[' and right(trim(@SourceUser), 1) = N']'
											then isnull(parsename(trim(@SourceUser), 1), trim(@SourceUser))
											else @SourceUser
										 end,
			@CleanTarget nvarchar(128) = case
											when @TargetUser is not null and left(trim(@TargetUser), 1) = N'[' and right(trim(@TargetUser), 1) = N']'
											then isnull(parsename(trim(@TargetUser), 1), trim(@TargetUser))
											else @TargetUser
										 end;

	if @CleanSource is null
		select	@CleanTarget = null;
	select	@CleanTarget = isnull(@CleanTarget, @CleanSource);

	;with x0 as
	(
		select	p.state_desc PermissionState,
				p.class ClassID,
				p.class_desc ClassDesc,
				p.major_id MajorID,
				p.minor_id MinorID,
				p.grantor_principal_id GrantorPrincipalID,
				p.grantee_principal_id GranteePrincipalID,
				string_agg(cast(lower(p.permission_name) as nvarchar(max)), N', ') within group (order by p.permission_name) PermissionType,
				quotename(isnull(@CleanTarget, dp.name)) TargetUser
		from sys.database_principals dp
			inner join sys.database_permissions p on p.grantee_principal_id = dp.principal_id
		where p.state_desc in ('GRANT', 'GRANT_WITH_GRANT_OPTION', 'DENY', 'REVOKE')
			and not (
						dp.principal_id = 0
						and p.class = 1
						and exists (
										select	1
										from sys.all_objects ao
										where ao.object_id = p.major_id
											and (ao.is_ms_shipped = 1 or ao.schema_id in (3, 4))
									)
					)
			and (
					(
						@CleanSource is null
						and dp.type in ('S', 'U', 'G', 'E', 'X', 'C', 'K', 'R')
						and dp.is_fixed_role = 0
						and dp.principal_id not in (1, 3, 4)
					)
					or dp.name = @CleanSource
				)
		group by p.state_desc, p.class, p.class_desc, p.major_id, p.minor_id, p.grantor_principal_id, p.grantee_principal_id, quotename(isnull(@CleanTarget, dp.name))
	),
	x1 as
	(
		select	x0.TargetUser,
				x0.PermissionType,
				x0.PermissionState,
				x0.ClassID,
				x0.ClassDesc,
				x0.MajorID,
				x0.MinorID,
				x0.GrantorPrincipalID,
				x0.GranteePrincipalID,
				case x0.ClassID
					when 0 then 1
					when 1 then isnull(o.principal_id, os.principal_id)
					when 3 then sc0.principal_id
					when 4 then isnull(d.owning_principal_id, 1)
					when 5 then a.principal_id
					when 6 then isnull(t.principal_id, ts.principal_id)
					when 10 then isnull(x.principal_id, xs.principal_id)
					when 15 then mt.principal_id
					when 16 then c.principal_id
					when 17 then s.principal_id
					when 18 then b.principal_id
					when 19 then r.principal_id
					when 23 then f.principal_id
					when 24 then sk.principal_id
					when 25 then cer.principal_id
					when 26 then ak.principal_id
					when 29 then sl.principal_id
					when 31 then sp.principal_id
					when 32 then dsc.principal_id
					when 34 then el.principal_id
				end OwnerPrincipalID,
				case x0.ClassID
					when 0 then N''
					when 1 then
						case
							when o.object_id is not null and (x0.MinorID = 0 or col_name(x0.MajorID, x0.MinorID) is not null)
							then N' on ' + quotename(os.name) + N'.' + quotename(o.name) + case when x0.MinorID > 0 then N'(' + quotename(col_name(x0.MajorID, x0.MinorID)) + N')' else N'' end
						end
					when 3 then N' on schema::' + quotename(sc0.name)
					when 4 then
						case d.type_desc
							when 'APPLICATION_ROLE' then N' on application role::' + quotename(d.name) collate database_default
							when 'DATABASE_ROLE' then N' on role::' + quotename(d.name) collate database_default
							else N' on user::' + quotename(d.name) collate database_default
						end
					when 5 then N' on assembly::' + quotename(a.name)
					when 6 then N' on type::' + quotename(ts.name) + N'.' + quotename(t.name)
					when 10 then N' on xml schema collection::' + quotename(xs.name) + N'.' + quotename(x.name)
					when 15 then N' on message type::' + quotename(mt.name)
					when 16 then N' on contract::' + quotename(c.name)
					when 17 then N' on service::' + quotename(s.name)
					when 18 then N' on remote service binding::' + quotename(b.name)
					when 19 then N' on route::' + quotename(r.name)
					when 23 then N' on fulltext catalog::' + quotename(f.name)
					when 24 then N' on symmetric key::' + quotename(sk.name)
					when 25 then N' on certificate::' + quotename(cer.name)
					when 26 then N' on asymmetric key::' + quotename(ak.name)
					when 29 then N' on fulltext stoplist::' + quotename(sl.name)
					when 31 then N' on search property list::' + quotename(sp.name)
					when 32 then N' on database scoped credential::' + quotename(dsc.name)
					when 34 then N' on external language::' + quotename(el.language)
				end TargetClause
		from x0
			left join sys.all_objects o on x0.ClassID = 1 and o.object_id = x0.MajorID
			left join sys.schemas os on os.schema_id = o.schema_id
			left join sys.schemas sc0 on x0.ClassID = 3 and sc0.schema_id = x0.MajorID
			left join sys.database_principals d on x0.ClassID = 4 and d.principal_id = x0.MajorID
			left join sys.assemblies a on x0.ClassID = 5 and a.assembly_id = x0.MajorID
			left join sys.types t on x0.ClassID = 6 and t.user_type_id = x0.MajorID
			left join sys.schemas ts on ts.schema_id = t.schema_id
			left join sys.xml_schema_collections x on x0.ClassID = 10 and x.xml_collection_id = x0.MajorID
			left join sys.schemas xs on xs.schema_id = x.schema_id
			left join sys.service_message_types mt on x0.ClassID = 15 and mt.message_type_id = x0.MajorID
			left join sys.service_contracts c on x0.ClassID = 16 and c.service_contract_id = x0.MajorID
			left join sys.services s on x0.ClassID = 17 and s.service_id = x0.MajorID
			left join sys.remote_service_bindings b on x0.ClassID = 18 and b.remote_service_binding_id = x0.MajorID
			left join sys.routes r on x0.ClassID = 19 and r.route_id = x0.MajorID
			left join sys.fulltext_catalogs f on x0.ClassID = 23 and f.fulltext_catalog_id = x0.MajorID
			left join sys.symmetric_keys sk on x0.ClassID = 24 and sk.symmetric_key_id = x0.MajorID
			left join sys.certificates cer on x0.ClassID = 25 and cer.certificate_id = x0.MajorID
			left join sys.asymmetric_keys ak on x0.ClassID = 26 and ak.asymmetric_key_id = x0.MajorID
			left join sys.fulltext_stoplists sl on x0.ClassID = 29 and sl.stoplist_id = x0.MajorID
			left join sys.registered_search_property_lists sp on x0.ClassID = 31 and sp.property_list_id = x0.MajorID
			left join sys.database_scoped_credentials dsc on x0.ClassID = 32 and dsc.credential_id = x0.MajorID
			left join sys.external_languages el on x0.ClassID = 34 and el.external_language_id = x0.MajorID
	),
	GrantChain as
	(
		select	x1.ClassID, x1.MajorID, x1.MinorID, x1.PermissionState, x1.GrantorPrincipalID, x1.GranteePrincipalID,
				0 Depth,
				cast(N',' + cast(x1.GrantorPrincipalID as nvarchar(20)) + N',' + cast(x1.GranteePrincipalID as nvarchar(20)) + N',' as nvarchar(max)) Visited
		from x1
		where x1.TargetClause is not null
			and (x1.GrantorPrincipalID = 1 or x1.GrantorPrincipalID = isnull(x1.OwnerPrincipalID, 1))
		union all
		select	c.ClassID, c.MajorID, c.MinorID, c.PermissionState, c.GrantorPrincipalID, c.GranteePrincipalID,
				p.Depth + 1,
				p.Visited + cast(c.GranteePrincipalID as nvarchar(20)) + N','
		from GrantChain p
			inner join x1 c on c.TargetClause is not null
				and c.GrantorPrincipalID = p.GranteePrincipalID
				and c.GrantorPrincipalID <> 1
				and c.GrantorPrincipalID <> isnull(c.OwnerPrincipalID, 1)
				and (
						(c.ClassID = p.ClassID and c.MajorID = p.MajorID and (c.MinorID = p.MinorID or p.MinorID = 0))
						or p.ClassID in (0, 3)
					)
		where p.PermissionState in ('GRANT_WITH_GRANT_OPTION', 'GRANT')
			and p.Depth < 32
			and charindex(N',' + cast(c.GranteePrincipalID as nvarchar(20)) + N',', p.Visited) = 0
	),
	PermDepth as
	(
		select	ClassID, MajorID, MinorID, GrantorPrincipalID, GranteePrincipalID, min(Depth) GrantDepth
		from GrantChain
		group by ClassID, MajorID, MinorID, GrantorPrincipalID, GranteePrincipalID
	),
	x2 as
	(
		select	'Securable: ' + x1.ClassDesc Type,
				x1.TargetUser,
				x1.ClassDesc,
				x1.MajorID,
				x1.MinorID,
				x1.PermissionState,
				x1.GrantorPrincipalID,
				isnull(pd.GrantDepth, 999) GrantDepth,
				case x1.PermissionState
					when 'GRANT' then N'grant ' + x1.PermissionType + x1.TargetClause + N' to ' + x1.TargetUser + g.GrantorClause + N';'
					when 'GRANT_WITH_GRANT_OPTION' then N'grant ' + x1.PermissionType + x1.TargetClause + N' to ' + x1.TargetUser + N' with grant option' + g.GrantorClause + N';'
					when 'DENY' then N'deny ' + x1.PermissionType + x1.TargetClause + N' to ' + x1.TargetUser + N' cascade' + g.GrantorClause + N';'
					when 'REVOKE' then N'revoke ' + x1.PermissionType + x1.TargetClause + N' from ' + x1.TargetUser + N' cascade' + g.GrantorClause + N';'
				end SQL
		from x1
			left join PermDepth pd on pd.ClassID = x1.ClassID
				and pd.MajorID = x1.MajorID
				and pd.MinorID = x1.MinorID
				and pd.GrantorPrincipalID = x1.GrantorPrincipalID
				and pd.GranteePrincipalID = x1.GranteePrincipalID
			cross apply (
							select	case
										when x1.GrantorPrincipalID <> isnull(x1.OwnerPrincipalID, 1)
											and x1.GrantorPrincipalID <> 1
											and user_name(x1.GrantorPrincipalID) is not null
										then N' as ' + quotename(user_name(x1.GrantorPrincipalID))
										else N''
									end GrantorClause
						) g
	)
	insert into @ret (Type, SQL)
		select	x2.Type, x2.SQL
		from x2
		where x2.SQL is not null
		order by x2.GrantDepth,
			x2.MinorID,
			case x2.PermissionState when 'GRANT_WITH_GRANT_OPTION' then 1 when 'GRANT' then 2 when 'DENY' then 3 else 4 end,
			x2.TargetUser,
			x2.ClassDesc,
			x2.MajorID,
			x2.GrantorPrincipalID;

	insert into @ret (Type, SQL)
		select	'RoleMember', N'alter role ' + quotename(r.name) + N' add member ' + quotename(isnull(@CleanTarget, p.name)) + N';'
		from sys.database_principals p
			inner join sys.database_role_members rm on rm.member_principal_id = p.principal_id
			inner join sys.database_principals r on r.principal_id = rm.role_principal_id
		where (
					@CleanSource is null
					and p.type in ('S', 'U', 'G', 'E', 'X', 'C', 'K', 'R')
					and p.is_fixed_role = 0
					and p.principal_id not in (0, 1, 3, 4)
				)
			or p.name = @CleanSource
		order by r.name, isnull(@CleanTarget, p.name);

	return;
end
go
