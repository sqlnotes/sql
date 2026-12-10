/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/010-Security/modules/1070%20Procedures/z.usp_CopyUserPermission.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/010-Security/docs/reference/z.usp_CopyUserPermission.md

Copies database-scoped permissions and optionally database role memberships from one
database principal (user or user-defined role) to another within @DatabaseName in
either additive merge mode (@ReplaceExisting = 0, with DENY taking precedence) or
exact replace mode (@ReplaceExisting = 1). Supports @ShowPlan = 1 for previewing
execution plans or generating standalone scripts to run in other databases.
*/
create or alter procedure z.usp_CopyUserPermission
(
	@SourceUser nvarchar(max),
	@TargetUser nvarchar(max) = null,
	@ReplaceExisting bit = 0,
	@CopyRoleMembership bit = 1,
	@ShowPlan bit = 0,
	@DatabaseName nvarchar(max) = null
)
as
begin
	set nocount on;
	declare	@IsReplace bit = isnull(@ReplaceExisting, 0),
			@ShouldCopyRoles bit = isnull(@CopyRoleMembership, 1),
			@IsShowPlan bit = isnull(@ShowPlan, 0);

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

	if nullif(trim(@SourceUser), N'') is null
		throw 50000, '@SourceUser must identify an existing database user or user-defined database role in the target database.', 1;

	if @TargetUser is null and @IsShowPlan = 0
		throw 50000, '@TargetUser must identify an existing database user or user-defined database role in the target database.', 1;

	if @TargetUser is not null and nullif(trim(@TargetUser), N'') is null
		throw 50000, '@TargetUser must identify an existing database user or user-defined database role in the target database.', 1;

	declare	@UnquotedSourceUser nvarchar(max), @UnquotedTargetUser nvarchar(max);
	if datalength(@SourceUser) >= 6
		and left(@SourceUser, 1) = N'['
		and right(@SourceUser, 1) = N']'
	begin
		declare	@InnerSourceUser nvarchar(max) = substring(@SourceUser, 2, (datalength(@SourceUser) / 2) - 2);
		if charindex(N']', replace(@InnerSourceUser, N']]', N'')) = 0
			select	@UnquotedSourceUser = replace(@InnerSourceUser, N']]', N']');
	end;

	if @TargetUser is not null
		and datalength(@TargetUser) >= 6
		and left(@TargetUser, 1) = N'['
		and right(@TargetUser, 1) = N']'
	begin
		declare	@InnerTargetUser nvarchar(max) = substring(@TargetUser, 2, (datalength(@TargetUser) / 2) - 2);
		if charindex(N']', replace(@InnerTargetUser, N']]', N'')) = 0
			select	@UnquotedTargetUser = replace(@InnerTargetUser, N']]', N']');
	end;

	declare	@DatabaseExecutor nvarchar(300) = quotename(@TargetDatabase) + N'.sys.sp_executesql';

	declare	@SourcePrincipalID int, @SourceName sysname, @SourceType char(1), @SourceIsFixedRole bit,
			@TargetPrincipalID int, @TargetName sysname, @TargetType char(1), @TargetIsFixedRole bit;

	declare	@ResolveSQL nvarchar(max) = N'
if @UnquotedSourceUser is not null and datalength(@UnquotedSourceUser) <= 256
	select	@SourcePrincipalID = dp.principal_id,
			@SourceName = dp.name,
			@SourceType = dp.type,
			@SourceIsFixedRole = dp.is_fixed_role
	from sys.database_principals dp
	where dp.name = @UnquotedSourceUser
		and datalength(dp.name) = datalength(@UnquotedSourceUser);

if @SourcePrincipalID is null and datalength(@SourceUser) <= 256
	select	@SourcePrincipalID = dp.principal_id,
			@SourceName = dp.name,
			@SourceType = dp.type,
			@SourceIsFixedRole = dp.is_fixed_role
	from sys.database_principals dp
	where dp.name = @SourceUser
		and datalength(dp.name) = datalength(@SourceUser);

if @TargetUser is not null
begin
	if @UnquotedTargetUser is not null and datalength(@UnquotedTargetUser) <= 256
		select	@TargetPrincipalID = dp.principal_id,
				@TargetName = dp.name,
				@TargetType = dp.type,
				@TargetIsFixedRole = dp.is_fixed_role
		from sys.database_principals dp
		where dp.name = @UnquotedTargetUser
			and datalength(dp.name) = datalength(@UnquotedTargetUser);

	if @TargetPrincipalID is null and datalength(@TargetUser) <= 256
		select	@TargetPrincipalID = dp.principal_id,
				@TargetName = dp.name,
				@TargetType = dp.type,
				@TargetIsFixedRole = dp.is_fixed_role
		from sys.database_principals dp
		where dp.name = @TargetUser
			and datalength(dp.name) = datalength(@TargetUser);
end;';

	exec @DatabaseExecutor	@ResolveSQL,
							N'@SourceUser nvarchar(max), @UnquotedSourceUser nvarchar(max), @TargetUser nvarchar(max), @UnquotedTargetUser nvarchar(max), @SourcePrincipalID int output, @SourceName sysname output, @SourceType char(1) output, @SourceIsFixedRole bit output, @TargetPrincipalID int output, @TargetName sysname output, @TargetType char(1) output, @TargetIsFixedRole bit output',
							@SourceUser = @SourceUser, @UnquotedSourceUser = @UnquotedSourceUser,
							@TargetUser = @TargetUser, @UnquotedTargetUser = @UnquotedTargetUser,
							@SourcePrincipalID = @SourcePrincipalID output, @SourceName = @SourceName output,
							@SourceType = @SourceType output, @SourceIsFixedRole = @SourceIsFixedRole output,
							@TargetPrincipalID = @TargetPrincipalID output, @TargetName = @TargetName output,
							@TargetType = @TargetType output, @TargetIsFixedRole = @TargetIsFixedRole output;

	if @SourcePrincipalID is null
		or @SourceType not in ('S', 'U', 'G', 'E', 'X', 'C', 'K', 'R')
		or @SourceIsFixedRole = 1
		or @SourcePrincipalID in (1, 3, 4)
		throw 50000, '@SourceUser must identify an existing database user or user-defined database role in the target database.', 1;

	declare	@IsStandaloneScript bit = 0,
			@EffectiveTargetName sysname,
			@EffectiveTargetID int,
			@EffectiveTargetType char(1);

	if @TargetUser is null
		select	@IsStandaloneScript = 1,
				@EffectiveTargetName = @SourceName;
	else if @TargetPrincipalID = @SourcePrincipalID
	begin
		if @IsShowPlan = 0
			return;
		select	@IsStandaloneScript = 1,
				@EffectiveTargetName = @SourceName;
	end
	else if @TargetPrincipalID is not null
	begin
		if @TargetType not in ('S', 'U', 'G', 'E', 'X', 'C', 'K', 'R')
			or @TargetIsFixedRole = 1
			or @TargetPrincipalID in (0, 1, 3, 4)
			throw 50000, '@TargetUser must identify an existing database user or user-defined database role in the target database.', 1;

		select	@EffectiveTargetName = @TargetName,
				@EffectiveTargetID = @TargetPrincipalID,
				@EffectiveTargetType = @TargetType;
	end
	else
	begin
		if @IsShowPlan = 0
			throw 50000, '@TargetUser must identify an existing database user or user-defined database role in the target database.', 1;

		declare	@CandidateTargetName nvarchar(max) = isnull(@UnquotedTargetUser, @TargetUser);
		if nullif(trim(@CandidateTargetName), N'') is null or datalength(@CandidateTargetName) > 256
			throw 50000, '@TargetUser must be a valid principal name (at most 128 characters).', 1;

		select	@IsStandaloneScript = 1,
				@EffectiveTargetName = cast(@CandidateTargetName as sysname);
	end;

	create table #PermScript (Ordinal int identity(1, 1) not null primary key, PartName varchar(40) not null, Definition nvarchar(max) not null);
	create table #UserPermissions (Ordinal int identity(1, 1) not null primary key, Side char(1) not null, ClassID tinyint not null, MajorID int not null, MinorID int not null, PermissionName nvarchar(128) not null, StateDesc nvarchar(60) not null, GrantorPrincipalID int not null, GrantorName nvarchar(128), IsOwnerGrant bit not null, SecurableOwnerID int, SecurableClause nvarchar(600) not null, ColumnName nvarchar(128));
	create table #UserRoles (Side char(1) not null, RolePrincipalID int not null, RoleName nvarchar(128) not null);

	declare	@MetadataSQL nvarchar(max) = N'
;with RawPerms as
(
	select	x.Side,
			p.class ClassID,
			p.major_id MajorID,
			p.minor_id MinorID,
			p.permission_name PermissionName,
			p.state_desc StateDesc,
			p.grantor_principal_id GrantorPrincipalID,
			user_name(p.grantor_principal_id) GrantorName,
			case p.class
				when 0 then 1
				when 1 then isnull(o.principal_id, os.principal_id)
				when 3 then s.principal_id
				when 4 then isnull(dp.owning_principal_id, 1)
				when 5 then a.principal_id
				when 6 then isnull(t.principal_id, ts.principal_id)
				when 10 then isnull(xsc.principal_id, xs.principal_id)
				when 15 then mt.principal_id
				when 16 then sc.principal_id
				when 17 then sv.principal_id
				when 18 then rsb.principal_id
				when 19 then rt.principal_id
				when 23 then fc.principal_id
				when 24 then sk.principal_id
				when 25 then cer.principal_id
				when 26 then ak.principal_id
				when 29 then fsl.principal_id
				when 30 then spl.principal_id
				when 31 then el.principal_id
				when 32 then dsc.principal_id
			end SecurableOwnerID,
			case p.class
				when 0 then N'''' collate database_default
				when 1 then (N'' on object::'' + quotename(os.name) + N''.'' + quotename(o.name)) collate database_default
				when 3 then (N'' on schema::'' + quotename(s.name)) collate database_default
				when 4 then (case dp.type when ''A'' then N'' on application role::'' when ''R'' then N'' on role::'' else N'' on user::'' end + quotename(dp.name)) collate database_default
				when 5 then (N'' on assembly::'' + quotename(a.name)) collate database_default
				when 6 then (N'' on type::'' + quotename(ts.name) + N''.'' + quotename(t.name)) collate database_default
				when 10 then (N'' on xml schema collection::'' + quotename(xs.name) + N''.'' + quotename(xsc.name)) collate database_default
				when 15 then (N'' on message type::'' + quotename(mt.name)) collate database_default
				when 16 then (N'' on contract::'' + quotename(sc.name)) collate database_default
				when 17 then (N'' on service::'' + quotename(sv.name)) collate database_default
				when 18 then (N'' on remote service binding::'' + quotename(rsb.name)) collate database_default
				when 19 then (N'' on route::'' + quotename(rt.name)) collate database_default
				when 23 then (N'' on fulltext catalog::'' + quotename(fc.name)) collate database_default
				when 24 then (N'' on symmetric key::'' + quotename(sk.name)) collate database_default
				when 25 then (N'' on certificate::'' + quotename(cer.name)) collate database_default
				when 26 then (N'' on asymmetric key::'' + quotename(ak.name)) collate database_default
				when 29 then (N'' on fulltext stoplist::'' + quotename(fsl.name)) collate database_default
				when 30 then (N'' on search property list::'' + quotename(spl.name)) collate database_default
				when 31 then (N'' on external language::'' + quotename(el.language)) collate database_default
				when 32 then (N'' on database scoped credential::'' + quotename(dsc.name)) collate database_default
			end SecurableClause,
			case when p.class = 1 and p.minor_id > 0 then col_name(p.major_id, p.minor_id) end ColumnName
	from (values
			(''S'', @SourcePrincipalID),
			(''T'', @EffectiveTargetID)
		 ) x(Side, PrincipalID)
		inner join sys.database_permissions p on p.grantee_principal_id = x.PrincipalID
		left join sys.all_objects o on p.class = 1 and o.object_id = p.major_id
		left join sys.schemas os on os.schema_id = o.schema_id
		left join sys.schemas s on p.class = 3 and s.schema_id = p.major_id
		left join sys.database_principals dp on p.class = 4 and dp.principal_id = p.major_id
		left join sys.assemblies a on p.class = 5 and a.assembly_id = p.major_id
		left join sys.types t on p.class = 6 and t.user_type_id = p.major_id
		left join sys.schemas ts on ts.schema_id = t.schema_id
		left join sys.xml_schema_collections xsc on p.class = 10 and xsc.xml_collection_id = p.major_id
		left join sys.schemas xs on xs.schema_id = xsc.schema_id
		left join sys.service_message_types mt on p.class = 15 and mt.message_type_id = p.major_id
		left join sys.service_contracts sc on p.class = 16 and sc.service_contract_id = p.major_id
		left join sys.services sv on p.class = 17 and sv.service_id = p.major_id
		left join sys.remote_service_bindings rsb on p.class = 18 and rsb.remote_service_binding_id = p.major_id
		left join sys.routes rt on p.class = 19 and rt.route_id = p.major_id
		left join sys.fulltext_catalogs fc on p.class = 23 and fc.fulltext_catalog_id = p.major_id
		left join sys.symmetric_keys sk on p.class = 24 and sk.symmetric_key_id = p.major_id
		left join sys.certificates cer on p.class = 25 and cer.certificate_id = p.major_id
		left join sys.asymmetric_keys ak on p.class = 26 and ak.asymmetric_key_id = p.major_id
		left join sys.fulltext_stoplists fsl on p.class = 29 and fsl.stoplist_id = p.major_id
		left join sys.registered_search_property_lists spl on p.class = 30 and spl.property_list_id = p.major_id
		left join sys.external_languages el on p.class = 31 and el.external_language_id = p.major_id
		left join sys.database_scoped_credentials dsc on p.class = 32 and dsc.credential_id = p.major_id
	where p.state_desc in (''GRANT'', ''GRANT_WITH_GRANT_OPTION'', ''DENY'', ''REVOKE'')
)
insert into #UserPermissions(
								Side, ClassID, MajorID, MinorID, PermissionName,
								StateDesc, GrantorPrincipalID, GrantorName, IsOwnerGrant, SecurableOwnerID,
								SecurableClause, ColumnName
							)
	select	r.Side,
			r.ClassID,
			r.MajorID,
			r.MinorID,
			r.PermissionName,
			r.StateDesc,
			r.GrantorPrincipalID,
			r.GrantorName,
			iif(r.GrantorPrincipalID = 1 or r.GrantorPrincipalID = r.SecurableOwnerID, 1, 0),
			r.SecurableOwnerID,
			r.SecurableClause,
			r.ColumnName
	from RawPerms r
	where r.SecurableClause is not null
		and (r.MinorID = 0 or (r.ClassID = 1 and r.ColumnName is not null))
		and not (isnull(@EffectiveTargetType, '''') = ''R'' and r.ClassID = 0 and r.PermissionName = N''CONNECT'')
		and not (
					r.Side = ''S''
					and @EffectiveTargetID is not null
					and (
							r.SecurableOwnerID = @EffectiveTargetID
							or (r.ClassID = 4 and r.MajorID = @EffectiveTargetID)
							or r.GrantorPrincipalID = @EffectiveTargetID
						)
				)
	order by r.Side,
		r.ClassID,
		r.MajorID,
		r.MinorID,
		case r.StateDesc when ''GRANT_WITH_GRANT_OPTION'' then 1 when ''GRANT'' then 2 when ''DENY'' then 3 else 4 end,
		r.GrantorPrincipalID,
		r.PermissionName;

if @ShouldCopyRoles = 1
	insert into #UserRoles (Side, RolePrincipalID, RoleName)
		select	x.Side, rm.role_principal_id, r.name
		from (values
				(''S'', @SourcePrincipalID),
				(''T'', @EffectiveTargetID)
			 ) x(Side, PrincipalID)
			inner join sys.database_role_members rm on rm.member_principal_id = x.PrincipalID
			inner join sys.database_principals r on r.principal_id = rm.role_principal_id
		where not (x.Side = ''S'' and @EffectiveTargetID is not null and rm.role_principal_id = @EffectiveTargetID);';

	exec @DatabaseExecutor	@MetadataSQL,
							N'@SourcePrincipalID int, @EffectiveTargetID int, @EffectiveTargetType char(1), @ShouldCopyRoles bit',
							@SourcePrincipalID = @SourcePrincipalID,
							@EffectiveTargetID = @EffectiveTargetID,
							@EffectiveTargetType = @EffectiveTargetType,
							@ShouldCopyRoles = @ShouldCopyRoles;

	declare	@QuotedTarget nvarchar(258) = quotename(@EffectiveTargetName);

	if @IsStandaloneScript = 1
	begin
		insert into #PermScript (PartName, Definition)
			select	'Permission',
					case StateDesc
						when 'DENY' then N'deny '
						when 'REVOKE' then N'revoke '
						else N'grant '
					end
					+ lower(PermissionName)
					+ SecurableClause
					+ isnull(N' (' + quotename(ColumnName) + N')', N'')
					+ iif(StateDesc = 'REVOKE', N' from ', N' to ') + @QuotedTarget
					+ case StateDesc
						when 'GRANT_WITH_GRANT_OPTION' then N' with grant option'
						when 'REVOKE' then N' cascade'
						else N''
					end
					+ iif(IsOwnerGrant = 0 and GrantorName is not null, N' as ' + quotename(GrantorName), N'')
					+ N';'
			from #UserPermissions
			where Side = 'S'
			order by ClassID,
				MajorID,
				MinorID,
				case StateDesc when 'GRANT_WITH_GRANT_OPTION' then 1 when 'GRANT' then 2 when 'DENY' then 3 else 4 end,
				GrantorPrincipalID,
				PermissionName,
				Ordinal;

		if @ShouldCopyRoles = 1
			insert into #PermScript (PartName, Definition)
				select	'Role Membership',
						N'alter role ' + quotename(RoleName) + N' add member ' + @QuotedTarget + N';'
				from #UserRoles
				where Side = 'S'
				order by RoleName;
	end
	else if @IsReplace = 1
	begin
		declare	@SourceHasConnect bit = iif(exists (select 1 from #UserPermissions where Side = 'S' and ClassID = 0 and PermissionName = N'CONNECT'), 1, 0),
				@SourceHasPlainGrantConnect bit = iif(exists (select 1 from #UserPermissions where Side = 'S' and ClassID = 0 and PermissionName = N'CONNECT' and StateDesc = N'GRANT' and IsOwnerGrant = 1), 1, 0),
				@TargetHasPlainGrantConnect bit = iif(exists (select 1 from #UserPermissions where Side = 'T' and ClassID = 0 and PermissionName = N'CONNECT' and StateDesc = N'GRANT' and IsOwnerGrant = 1), 1, 0),
				@TargetHasWgoConnect bit = iif(exists (select 1 from #UserPermissions where Side = 'T' and ClassID = 0 and PermissionName = N'CONNECT' and StateDesc = N'GRANT_WITH_GRANT_OPTION' and IsOwnerGrant = 1), 1, 0);
		declare	@KeepPlainConnect bit = iif(@TargetHasPlainGrantConnect = 1 and (@SourceHasConnect = 0 or @SourceHasPlainGrantConnect = 1), 1, 0);

		if @ShouldCopyRoles = 1
			insert into #PermScript (PartName, Definition)
				select	'Drop Target Role Membership',
						N'alter role ' + quotename(t.RoleName) + N' drop member ' + @QuotedTarget + N';'
				from #UserRoles t
				where t.Side = 'T'
					and not exists (
										select	1
										from #UserRoles s
										where s.Side = 'S'
											and s.RolePrincipalID = t.RolePrincipalID
									)
				order by t.RoleName;

		insert into #PermScript (PartName, Definition)
			select	'Revoke Target Permission',
					N'revoke ' + lower(PermissionName)
					+ SecurableClause
					+ isnull(N' (' + quotename(ColumnName) + N')', N'')
					+ N' from ' + @QuotedTarget + N' cascade'
					+ iif(IsOwnerGrant = 0 and GrantorName is not null, N' as ' + quotename(GrantorName), N'')
					+ N';'
			from #UserPermissions
			where Side = 'T'
				and StateDesc in ('GRANT', 'GRANT_WITH_GRANT_OPTION', 'DENY')
				and not (@KeepPlainConnect = 1 and ClassID = 0 and PermissionName = N'CONNECT' and StateDesc = N'GRANT' and IsOwnerGrant = 1)
			order by ClassID desc, MajorID, MinorID desc, PermissionName, Ordinal;

		if @TargetHasWgoConnect = 1 and @SourceHasConnect = 0
			insert into #PermScript (PartName, Definition)
				values ('Permission', N'grant connect to ' + @QuotedTarget + N';');

		insert into #PermScript (PartName, Definition)
			select	'Permission',
					case StateDesc
						when 'DENY' then N'deny '
						when 'REVOKE' then N'revoke '
						else N'grant '
					end
					+ lower(PermissionName)
					+ SecurableClause
					+ isnull(N' (' + quotename(ColumnName) + N')', N'')
					+ iif(StateDesc = 'REVOKE', N' from ', N' to ') + @QuotedTarget
					+ case StateDesc
						when 'GRANT_WITH_GRANT_OPTION' then N' with grant option'
						when 'REVOKE' then N' cascade'
						else N''
					end
					+ iif(IsOwnerGrant = 0 and GrantorName is not null, N' as ' + quotename(GrantorName), N'')
					+ N';'
			from #UserPermissions
			where Side = 'S'
				and not (@KeepPlainConnect = 1 and ClassID = 0 and PermissionName = N'CONNECT' and StateDesc = N'GRANT' and IsOwnerGrant = 1)
			order by ClassID,
				MajorID,
				MinorID,
				case StateDesc when 'GRANT_WITH_GRANT_OPTION' then 1 when 'GRANT' then 2 when 'DENY' then 3 else 4 end,
				GrantorPrincipalID,
				PermissionName,
				Ordinal;

		if @ShouldCopyRoles = 1
			insert into #PermScript (PartName, Definition)
				select	'Role Membership',
						N'alter role ' + quotename(s.RoleName) + N' add member ' + @QuotedTarget + N';'
				from #UserRoles s
				where s.Side = 'S'
					and not exists (
										select	1
										from #UserRoles t
										where t.Side = 'T'
											and t.RolePrincipalID = s.RolePrincipalID
									)
				order by s.RoleName;
	end
	else
	begin
		create table #MergedPerms(
									ClassID tinyint not null, MajorID int not null, MinorID int not null, EffectiveGrantorID int not null, EffectiveGrantorName nvarchar(128),
									PermissionName nvarchar(128) not null, SecurableClause nvarchar(600) not null, ColumnName nvarchar(128), TargetState nvarchar(60),
									SourceState nvarchar(60), MergedState nvarchar(60) not null, ObjMergedState nvarchar(60)
								);

		;with Normalized as
		(
			select	Side,
					ClassID,
					MajorID,
					MinorID,
					iif(IsOwnerGrant = 1, 0, GrantorPrincipalID) EffectiveGrantorID,
					case when IsOwnerGrant = 1 then null else GrantorName end EffectiveGrantorName,
					PermissionName,
					SecurableClause,
					ColumnName,
					StateDesc
			from #UserPermissions
		),
		Combined as
		(
			select	ClassID,
					MajorID,
					MinorID,
					EffectiveGrantorID,
					max(EffectiveGrantorName) EffectiveGrantorName,
					PermissionName,
					max(SecurableClause) SecurableClause,
					max(ColumnName) ColumnName,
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
			group by ClassID, MajorID, MinorID, EffectiveGrantorID, PermissionName
		),
		ObjLevel as
		(
			select	MajorID,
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
			where ClassID = 1
				and MinorID = 0
		),
		Resolved as
		(
			select	c.ClassID,
					c.MajorID,
					c.MinorID,
					c.EffectiveGrantorID,
					c.EffectiveGrantorName,
					c.PermissionName,
					c.SecurableClause,
					c.ColumnName,
					c.TargetState,
					c.SourceState,
					o.ObjMergedState,
					case
						when c.TargetState = N'DENY' or c.SourceState = N'DENY' then N'DENY'
						when c.TargetState = N'GRANT_WITH_GRANT_OPTION' or c.SourceState = N'GRANT_WITH_GRANT_OPTION' then N'GRANT_WITH_GRANT_OPTION'
						when c.TargetState = N'GRANT' or c.SourceState = N'GRANT' then N'GRANT'
						when c.ClassID = 1 and c.MinorID > 0 and c.TargetState = N'REVOKE' and c.SourceState = N'REVOKE' then N'REVOKE'
						when c.ClassID = 1 and c.MinorID > 0 and c.TargetState = N'REVOKE' and c.SourceState is null and isnull(o.SourceHasObjGrant, 0) = 1 then N'CLEAR_REVOKE'
						when c.ClassID = 1 and c.MinorID > 0 and c.TargetState = N'REVOKE' and c.SourceState is null then N'REVOKE'
						when c.ClassID = 1 and c.MinorID > 0 and c.TargetState is null and c.SourceState = N'REVOKE' and isnull(o.TargetHasObjGrant, 0) = 0 then N'REVOKE'
					end MergedState
			from Combined c
				left join ObjLevel o on c.ClassID = 1
					and o.MajorID = c.MajorID
					and o.EffectiveGrantorID = c.EffectiveGrantorID
					and o.PermissionName = c.PermissionName
		)
		insert into #MergedPerms(
									ClassID, MajorID, MinorID, EffectiveGrantorID, EffectiveGrantorName,
									PermissionName, SecurableClause, ColumnName, TargetState,
									SourceState, MergedState, ObjMergedState
								)
			select	ClassID, MajorID, MinorID, EffectiveGrantorID, EffectiveGrantorName,
					PermissionName, SecurableClause, ColumnName, TargetState,
					SourceState, MergedState, ObjMergedState
			from Resolved
			where MergedState is not null;

		insert into #PermScript (PartName, Definition)
			select	'Permission',
					case m.MergedState
						when N'DENY' then N'deny '
						when N'REVOKE' then N'revoke '
						else N'grant '
					end
					+ lower(m.PermissionName)
					+ m.SecurableClause
					+ isnull(N' (' + quotename(m.ColumnName) + N')', N'')
					+ iif(m.MergedState = N'REVOKE', N' from ', N' to ') + @QuotedTarget
					+ case
						when m.MergedState = N'GRANT_WITH_GRANT_OPTION' then N' with grant option'
						when m.MergedState = N'CLEAR_REVOKE' and m.ObjMergedState = N'GRANT_WITH_GRANT_OPTION' then N' with grant option'
						when m.MergedState = N'REVOKE' then N' cascade'
						when m.MergedState = N'DENY'
							and (
									m.TargetState = N'GRANT_WITH_GRANT_OPTION'
									or (
											m.ClassID = 1
											and m.MinorID = 0
											and exists (
															select	1
															from #MergedPerms col
															where col.ClassID = 1
																and col.MajorID = m.MajorID
																and col.MinorID > 0
																and col.EffectiveGrantorID = m.EffectiveGrantorID
																and col.PermissionName = m.PermissionName
																and col.TargetState = N'GRANT_WITH_GRANT_OPTION'
														)
										)
								) then N' cascade'
						else N''
					end
					+ iif(m.EffectiveGrantorID > 0 and m.EffectiveGrantorName is not null, N' as ' + quotename(m.EffectiveGrantorName), N'')
					+ N';'
			from #MergedPerms m
			where (m.MergedState = N'DENY' and isnull(m.TargetState, N'') <> N'DENY')
				or (m.MergedState = N'GRANT_WITH_GRANT_OPTION' and isnull(m.TargetState, N'') <> N'GRANT_WITH_GRANT_OPTION')
				or (m.MergedState = N'GRANT' and m.TargetState is null)
				or (m.MergedState = N'REVOKE' and m.TargetState is null)
				or m.MergedState = N'CLEAR_REVOKE'
			order by m.ClassID,
				m.MajorID,
				m.MinorID,
				case m.MergedState when N'GRANT_WITH_GRANT_OPTION' then 1 when N'GRANT' then 2 when N'CLEAR_REVOKE' then 2 when N'DENY' then 3 else 4 end,
				m.EffectiveGrantorID,
				m.PermissionName;

		if @ShouldCopyRoles = 1
			insert into #PermScript (PartName, Definition)
				select	'Role Membership',
						N'alter role ' + quotename(s.RoleName) + N' add member ' + @QuotedTarget + N';'
				from #UserRoles s
				where s.Side = 'S'
					and not exists (
										select	1
										from #UserRoles t
										where t.Side = 'T'
											and t.RolePrincipalID = s.RolePrincipalID
									)
				order by s.RoleName;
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
