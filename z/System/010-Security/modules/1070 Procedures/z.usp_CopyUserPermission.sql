/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/010-Security/modules/1070%20Procedures/z.usp_CopyUserPermission.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/010-Security/docs/reference/z.usp_CopyUserPermission.md

Copies database-scoped permissions, optional role memberships, and optional explicit
ownership from one principal to another within @DatabaseName or across databases to
@TargetDatabaseName (additive merge or exact replace), or across all eligible principals
when @SourceUser is null (additive + optional ownership transfer).
*/
create or alter procedure z.usp_CopyUserPermission
(
	@SourceUser nvarchar(max) = null,
	@TargetUser nvarchar(max) = null,
	@ReplaceExisting bit = 0,
	@CopyRoleMembership bit = 1,
	@ShowPlan tinyint = 0,
	@DatabaseName nvarchar(max) = null,
	@TargetDatabaseName nvarchar(max) = null,
	@ExcludeServiceBroker bit = 1,
	@CopyOwnership bit = 0,
	@ContinueOnError bit = 1,
	@ExcludeSchemaZ bit = null,
	@PlanJson nvarchar(max) = null output
)
as
begin
	set nocount on;
	declare	@IsReplace bit = isnull(@ReplaceExisting, 0),
			@ShouldCopyRoles bit = isnull(@CopyRoleMembership, 1),
			@PlanMode tinyint = isnull(@ShowPlan, 0),
			@SkipSB bit = isnull(@ExcludeServiceBroker, 1),
			@ShouldCopyOwnership bit = isnull(@CopyOwnership, 0),
			@IsContinue bit = isnull(@ContinueOnError, 1);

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
			@IsAllPrincipals bit = iif(@SourceUser is null, 1, 0),
			@SourceExecutor nvarchar(300) = quotename(@SourceDatabase) + N'.sys.sp_executesql',
			@TargetExecutor nvarchar(300) = quotename(@ExecTargetDatabase) + N'.sys.sp_executesql';

	if @SourceUser is not null and nullif(trim(@SourceUser), N'') is null
		throw 50000, '@SourceUser must identify an existing database user or user-defined database role in the target database.', 1;
	if @SourceUser is null and @TargetUser is not null
		throw 50000, '@TargetUser cannot be specified when @SourceUser is null.', 1;
	if @SourceUser is null and @PlanMode = 0 and @IsCrossDb = 0
		throw 50000, '@TargetDatabaseName must identify a different database when @SourceUser is null and @ShowPlan = 0.', 1;
	if @SourceUser is null and @IsReplace = 1
		throw 50000, '@ReplaceExisting = 1 is not supported when @SourceUser is null.', 1;
	if @SourceUser is not null and @ShouldCopyOwnership = 1
		throw 50000, '@CopyOwnership = 1 is only supported when @SourceUser is null.', 1;
	if @SourceUser is not null and @IsCrossDb = 0 and @TargetUser is null and @PlanMode = 0
		throw 50000, '@TargetUser must identify an existing database user or user-defined database role in the target database.', 1;
	if @TargetUser is not null and nullif(trim(@TargetUser), N'') is null
		throw 50000, '@TargetUser must identify an existing database user or user-defined database role in the target database.', 1;

	declare	@HasSchemaZ bit = 0;
	if @ExcludeSchemaZ is null and @IsAllPrincipals = 1
	begin
		if db_id(@SourceDatabase) = db_id()
			select	@HasSchemaZ = 1;
		else
			exec @SourceExecutor	N'select @HasSchemaZ = iif(object_id(N''z.Systems'', N''U'') is not null, 1, 0);',
									N'@HasSchemaZ bit output',
									@HasSchemaZ = @HasSchemaZ output;
	end;
	declare	@SkipSchemaZ bit = isnull(@ExcludeSchemaZ, iif(@IsAllPrincipals = 1, @HasSchemaZ, 0)),
			@SkipCdc bit = iif(@IsAllPrincipals = 1 and exists (select 1 from sys.databases where database_id = db_id(@SourceDatabase) and is_cdc_enabled = 1), 1, 0);

	declare	@SourcePrincipalID int = null, @SourceName sysname = null, @SourceType char(1) = null, @SourceIsFixedRole bit = null,
			@TargetPrincipalID int = null, @TargetName sysname = null, @TargetType char(1) = null, @TargetIsFixedRole bit = null,
			@IsStandaloneScript bit = 0, @EffectiveTargetName sysname = null, @EffectiveTargetID int = null, @EffectiveTargetType char(1) = null;

	if @IsAllPrincipals = 0
	begin
		declare	@UnquotedSourceUser nvarchar(max), @UnquotedTargetUser nvarchar(max);
		if datalength(@SourceUser) >= 6 and left(@SourceUser, 1) = N'[' and right(@SourceUser, 1) = N']'
		begin
			declare	@InnerSourceUser nvarchar(max) = substring(@SourceUser, 2, (datalength(@SourceUser) / 2) - 2);
			if charindex(N']', replace(@InnerSourceUser, N']]', N'')) = 0
				select	@UnquotedSourceUser = replace(@InnerSourceUser, N']]', N']');
		end;

		if @TargetUser is not null and datalength(@TargetUser) >= 6 and left(@TargetUser, 1) = N'[' and right(@TargetUser, 1) = N']'
		begin
			declare	@InnerTargetUser nvarchar(max) = substring(@TargetUser, 2, (datalength(@TargetUser) / 2) - 2);
			if charindex(N']', replace(@InnerTargetUser, N']]', N'')) = 0
				select	@UnquotedTargetUser = replace(@InnerTargetUser, N']]', N']');
		end;

		declare	@ResolveOneSQL nvarchar(max) = N'
if @UnquotedName is not null and datalength(@UnquotedName) <= 256
	select	@PrincipalID = dp.principal_id,
			@ResolvedName = dp.name,
			@PrincipalType = dp.type,
			@IsFixedRole = dp.is_fixed_role
	from sys.database_principals dp
	where dp.name = @UnquotedName
		and datalength(dp.name) = datalength(@UnquotedName);

if @PrincipalID is null and datalength(@RawName) <= 256
	select	@PrincipalID = dp.principal_id,
			@ResolvedName = dp.name,
			@PrincipalType = dp.type,
			@IsFixedRole = dp.is_fixed_role
	from sys.database_principals dp
	where dp.name = @RawName
		and datalength(dp.name) = datalength(@RawName);';

		exec @SourceExecutor	@ResolveOneSQL,
								N'@RawName nvarchar(max), @UnquotedName nvarchar(max), @PrincipalID int output, @ResolvedName sysname output, @PrincipalType char(1) output, @IsFixedRole bit output',
								@RawName = @SourceUser, @UnquotedName = @UnquotedSourceUser,
								@PrincipalID = @SourcePrincipalID output, @ResolvedName = @SourceName output,
								@PrincipalType = @SourceType output, @IsFixedRole = @SourceIsFixedRole output;

		if @SourcePrincipalID is null
			or @SourceType not in ('S', 'U', 'G', 'E', 'X', 'C', 'K', 'R')
			or @SourceIsFixedRole = 1
			or @SourcePrincipalID in (1, 3, 4)
			throw 50000, '@SourceUser must identify an existing database user or user-defined database role in the target database.', 1;

		if @IsCrossDb = 0 and @TargetUser is null
			select	@IsStandaloneScript = 1,
					@EffectiveTargetName = @SourceName;
		else
		begin
			declare	@LookupRawTarget nvarchar(max) = isnull(@TargetUser, @SourceName),
					@LookupUnquotedTarget nvarchar(max) = case when @TargetUser is not null then @UnquotedTargetUser else @SourceName end;

			exec @TargetExecutor	@ResolveOneSQL,
									N'@RawName nvarchar(max), @UnquotedName nvarchar(max), @PrincipalID int output, @ResolvedName sysname output, @PrincipalType char(1) output, @IsFixedRole bit output',
									@RawName = @LookupRawTarget, @UnquotedName = @LookupUnquotedTarget,
									@PrincipalID = @TargetPrincipalID output, @ResolvedName = @TargetName output,
									@PrincipalType = @TargetType output, @IsFixedRole = @TargetIsFixedRole output;

			if @IsCrossDb = 0 and @TargetPrincipalID = @SourcePrincipalID
			begin
				if @PlanMode = 0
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
				if @PlanMode = 0
					throw 50000, '@TargetUser must identify an existing database user or user-defined database role in the target database.', 1;

				declare	@CandidateTargetName nvarchar(max) = isnull(@LookupUnquotedTarget, @LookupRawTarget);
				if nullif(trim(@CandidateTargetName), N'') is null or datalength(@CandidateTargetName) > 256
					throw 50000, '@TargetUser must be a valid principal name (at most 128 characters).', 1;

				select	@IsStandaloneScript = 1,
						@EffectiveTargetName = cast(@CandidateTargetName as sysname);
			end;
		end;
	end;

	create table #PermScript (Ordinal int identity(1, 1) not null primary key, PartName varchar(40) not null, Definition nvarchar(max) not null);
	create table #Ownership (Ordinal int identity(1, 1) not null primary key, SecurableClause nvarchar(600) not null, OwnerName nvarchar(128) not null);
	create table #UserPermissions(
									Ordinal int identity(1, 1) not null primary key, Side char(1) not null, ClassID tinyint not null, MajorID int not null, MinorID int not null,
									GranteePrincipalID int not null, GranteeName nvarchar(128) not null, PermissionName nvarchar(128) not null, StateDesc nvarchar(60) not null,
									GrantorPrincipalID int not null, GrantorName nvarchar(128), IsOwnerGrant bit not null, SecurableOwnerID int,
									SecurableSchema nvarchar(128), SecurableName nvarchar(128), SecurableSubType varchar(20),
									SecurableClause nvarchar(600) not null, ColumnName nvarchar(128), GrantDepth int not null default (999), SkipRow bit not null default (0)
								);
	create table #UserRoles (Side char(1) not null, RolePrincipalID int not null, RoleName nvarchar(128) not null, MemberName nvarchar(128) not null);

	declare	@SideMetaSQL nvarchar(max) = N'
if @Side = ''S'' and @ShouldCopyOwnership = 1
begin
	insert into #Ownership (SecurableClause, OwnerName)
		select	N''schema::'' + quotename(s.name), dp.name
		from sys.schemas s
			inner join sys.database_principals dp on dp.principal_id = s.principal_id
		where s.schema_id > 4 and s.schema_id < 16384 and s.principal_id <> 1
			and (@SkipSchemaZ = 0 or s.name <> N''z'')
			and (@SkipCdc = 0 or s.name <> N''cdc'')
		order by s.name;

	insert into #Ownership (SecurableClause, OwnerName)
		select	N''role::'' + quotename(r.name), dp.name
		from sys.database_principals r
			inner join sys.database_principals dp on dp.principal_id = r.owning_principal_id
		where r.type = ''R'' and r.is_fixed_role = 0 and r.principal_id > 4 and r.owning_principal_id <> 1
			and (@SkipCdc = 0 or (r.name <> N''cdc'' and dp.name <> N''cdc''))
		order by r.name;

	insert into #Ownership (SecurableClause, OwnerName)
		select	N''type::'' + quotename(s.name) + N''.'' + quotename(t.name), dp.name
		from sys.types t
			inner join sys.schemas s on s.schema_id = t.schema_id
			inner join sys.database_principals dp on dp.principal_id = t.principal_id
		where t.is_user_defined = 1 and t.principal_id is not null and t.principal_id <> s.principal_id
			and (@SkipSchemaZ = 0 or s.name <> N''z'')
			and (@SkipCdc = 0 or (s.name <> N''cdc'' and dp.name <> N''cdc''))
		order by s.name, t.name;

	insert into #Ownership (SecurableClause, OwnerName)
		select	N''xml schema collection::'' + quotename(s.name) + N''.'' + quotename(x.name), dp.name
		from sys.xml_schema_collections x
			inner join sys.schemas s on s.schema_id = x.schema_id
			inner join sys.database_principals dp on dp.principal_id = x.principal_id
		where x.xml_collection_id > 1 and x.principal_id is not null and x.principal_id <> s.principal_id
			and (@SkipSchemaZ = 0 or s.name <> N''z'')
			and (@SkipCdc = 0 or (s.name <> N''cdc'' and dp.name <> N''cdc''))
		order by s.name, x.name;

	insert into #Ownership (SecurableClause, OwnerName)
		select	N''object::'' + quotename(s.name) + N''.'' + quotename(o.name), dp.name
		from sys.objects o
			inner join sys.schemas s on s.schema_id = o.schema_id
			inner join sys.database_principals dp on dp.principal_id = o.principal_id
		where o.is_ms_shipped = 0 and o.parent_object_id = 0 and o.principal_id is not null and o.principal_id <> s.principal_id
			and s.name not in (N''sys'', N''INFORMATION_SCHEMA'')
			and (@SkipSchemaZ = 0 or s.name <> N''z'')
			and (@SkipCdc = 0 or s.name <> N''cdc'')
			and (@SkipSB = 0 or o.type <> ''SQ'')
		order by s.name, o.name;
end;

;with RawPerms as
(
	select	p.class ClassID,
			p.major_id MajorID,
			p.minor_id MinorID,
			p.grantee_principal_id GranteePrincipalID,
			isnull(@OverrideGranteeName, gr.name) GranteeName,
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
				when 31 then spl.principal_id
				when 32 then dsc.principal_id
				when 34 then el.principal_id
			end SecurableOwnerID,
			case p.class
				when 1 then os.name
				when 6 then ts.name
				when 10 then xs.name
			end SecurableSchema,
			case p.class
				when 1 then o.name
				when 3 then s.name
				when 4 then dp.name
				when 5 then a.name
				when 6 then t.name
				when 10 then xsc.name
				when 15 then mt.name
				when 16 then sc.name
				when 17 then sv.name
				when 18 then rsb.name
				when 19 then rt.name
				when 23 then fc.name
				when 24 then sk.name
				when 25 then cer.name
				when 26 then ak.name
				when 29 then fsl.name
				when 31 then spl.name
				when 32 then dsc.name
				when 34 then el.language
			end SecurableName,
			case when p.class = 4 then dp.type end SecurableSubType,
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
				when 31 then (N'' on search property list::'' + quotename(spl.name)) collate database_default
				when 32 then (N'' on database scoped credential::'' + quotename(dsc.name)) collate database_default
				when 34 then (N'' on external language::'' + quotename(el.language)) collate database_default
			end SecurableClause,
			case when p.class = 1 and p.minor_id > 0 then col_name(p.major_id, p.minor_id) end ColumnName
	from sys.database_permissions p
		inner join sys.database_principals gr on gr.principal_id = p.grantee_principal_id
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
		left join sys.registered_search_property_lists spl on p.class = 31 and spl.property_list_id = p.major_id
		left join sys.database_scoped_credentials dsc on p.class = 32 and dsc.credential_id = p.major_id
		left join sys.external_languages el on p.class = 34 and el.external_language_id = p.major_id
	where p.state_desc in (''GRANT'', ''GRANT_WITH_GRANT_OPTION'', ''DENY'', ''REVOKE'')
		and not (gr.principal_id = 0 and p.class = 1 and (o.is_ms_shipped = 1 or o.schema_id in (3, 4)))
		and (
				(@FilterPrincipalID is not null and p.grantee_principal_id = @FilterPrincipalID)
				or (
						@FilterPrincipalID is null
						and gr.type in (''S'', ''U'', ''G'', ''E'', ''X'', ''C'', ''K'', ''R'')
						and gr.is_fixed_role = 0
						and gr.principal_id not in (1, 3, 4)
					)
			)
		and not (@SkipSB = 1 and (p.class in (15, 16, 17, 18, 19) or (p.class = 1 and o.type = ''SQ'')))
		and not (
					@SkipSchemaZ = 1
					and (
							(p.class = 1 and os.name = N''z'')
							or (p.class = 3 and s.name = N''z'')
							or (p.class = 6 and ts.name = N''z'')
							or (p.class = 10 and xs.name = N''z'')
						)
				)
		and not (
					@SkipCdc = 1
					and (
							gr.name = N''cdc''
							or (p.class = 1 and os.name = N''cdc'')
							or (p.class = 3 and s.name = N''cdc'')
							or (p.class = 4 and dp.name = N''cdc'')
							or (p.class = 6 and ts.name = N''cdc'')
							or (p.class = 10 and xs.name = N''cdc'')
						)
				)
),
OwnerMarked as
(
	select	r.*,
			iif(r.GrantorPrincipalID = 1 or r.GrantorPrincipalID = r.SecurableOwnerID, 1, 0) IsOwnerGrant
	from RawPerms r
	where r.SecurableClause is not null
		and (r.MinorID = 0 or (r.ClassID = 1 and r.ColumnName is not null))
),
GrantChain as
(
	select	m.ClassID, m.MajorID, m.MinorID, m.PermissionName, m.StateDesc, m.GrantorPrincipalID, m.GranteePrincipalID,
			0 Depth,
			cast(N'','' + cast(m.GrantorPrincipalID as nvarchar(20)) + N'','' + cast(m.GranteePrincipalID as nvarchar(20)) + N'','' as nvarchar(max)) Visited
	from OwnerMarked m
	where m.IsOwnerGrant = 1
	union all
	select	c.ClassID, c.MajorID, c.MinorID, c.PermissionName, c.StateDesc, c.GrantorPrincipalID, c.GranteePrincipalID,
			p.Depth + 1,
			p.Visited + cast(c.GranteePrincipalID as nvarchar(20)) + N'',''
	from GrantChain p
		inner join OwnerMarked c on c.GrantorPrincipalID = p.GranteePrincipalID
			and c.IsOwnerGrant = 0
			and (
					(
						c.ClassID = p.ClassID
						and c.MajorID = p.MajorID
						and (c.PermissionName = p.PermissionName or p.PermissionName = N''CONTROL'')
						and (c.MinorID = p.MinorID or p.MinorID = 0)
					)
					or (
						p.ClassID in (0, 3)
						and (c.PermissionName = p.PermissionName or p.PermissionName = N''CONTROL'')
					)
				)
	where (p.StateDesc = ''GRANT_WITH_GRANT_OPTION'' or (p.PermissionName = N''CONTROL'' and p.StateDesc = ''GRANT''))
		and p.Depth < 32
		and charindex(N'','' + cast(c.GranteePrincipalID as nvarchar(20)) + N'','', p.Visited) = 0
),
PermDepth as
(
	select	ClassID, MajorID, MinorID, PermissionName, GrantorPrincipalID, GranteePrincipalID, min(Depth) GrantDepth
	from GrantChain
	group by ClassID, MajorID, MinorID, PermissionName, GrantorPrincipalID, GranteePrincipalID
)
insert into #UserPermissions(
								Side, ClassID, MajorID, MinorID, GranteePrincipalID, GranteeName,
								PermissionName, StateDesc, GrantorPrincipalID, GrantorName, IsOwnerGrant, SecurableOwnerID,
								SecurableSchema, SecurableName, SecurableSubType, SecurableClause, ColumnName, GrantDepth
							)
	select	@Side, m.ClassID, m.MajorID, m.MinorID, m.GranteePrincipalID, m.GranteeName,
			m.PermissionName, m.StateDesc, m.GrantorPrincipalID, m.GrantorName, m.IsOwnerGrant, m.SecurableOwnerID,
			m.SecurableSchema, m.SecurableName, m.SecurableSubType, m.SecurableClause, m.ColumnName, isnull(d.GrantDepth, 999)
	from OwnerMarked m
		left join PermDepth d on d.ClassID = m.ClassID
			and d.MajorID = m.MajorID
			and d.MinorID = m.MinorID
			and d.PermissionName = m.PermissionName
			and d.GrantorPrincipalID = m.GrantorPrincipalID
			and d.GranteePrincipalID = m.GranteePrincipalID
	order by isnull(d.GrantDepth, 999),
		m.ClassID, m.MajorID, m.MinorID,
		case m.StateDesc when ''GRANT_WITH_GRANT_OPTION'' then 1 when ''GRANT'' then 2 when ''DENY'' then 3 else 4 end,
		m.GranteeName, m.GrantorPrincipalID, m.PermissionName;

if @ShouldCopyRoles = 1
	insert into #UserRoles (Side, RolePrincipalID, RoleName, MemberName)
		select	@Side, rm.role_principal_id, r.name, isnull(@OverrideGranteeName, m.name)
		from sys.database_role_members rm
			inner join sys.database_principals r on r.principal_id = rm.role_principal_id
			inner join sys.database_principals m on m.principal_id = rm.member_principal_id
		where (
					(@FilterPrincipalID is not null and rm.member_principal_id = @FilterPrincipalID)
					or (@FilterPrincipalID is null and m.principal_id > 4 and m.is_fixed_role = 0)
				)
			and (@SkipCdc = 0 or (r.name <> N''cdc'' and m.name <> N''cdc''))
		order by r.name, m.name;';

	exec @SourceExecutor	@SideMetaSQL,
							N'@Side char(1), @FilterPrincipalID int, @OverrideGranteeName nvarchar(128), @ShouldCopyOwnership bit, @ShouldCopyRoles bit, @SkipSB bit, @SkipSchemaZ bit, @SkipCdc bit',
							@Side = 'S',
							@FilterPrincipalID = @SourcePrincipalID,
							@OverrideGranteeName = @EffectiveTargetName,
							@ShouldCopyOwnership = @ShouldCopyOwnership,
							@ShouldCopyRoles = @ShouldCopyRoles,
							@SkipSB = @SkipSB,
							@SkipSchemaZ = @SkipSchemaZ,
							@SkipCdc = @SkipCdc;

	if @IsAllPrincipals = 1
	begin
		insert into #PermScript (PartName, Definition)
			select	'Ownership',
					N'alter authorization on ' + SecurableClause + N' to ' + quotename(OwnerName) + N';'
			from #Ownership
			order by Ordinal;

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
					+ iif(StateDesc = 'REVOKE', N' from ', N' to ') + quotename(GranteeName)
					+ case StateDesc
						when 'GRANT_WITH_GRANT_OPTION' then N' with grant option'
						when 'REVOKE' then N' cascade'
						when 'DENY' then N' cascade'
						else N''
					end
					+ iif(IsOwnerGrant = 0 and GrantorName is not null, N' as ' + quotename(GrantorName), N'')
					+ N';'
			from #UserPermissions
			where Side = 'S'
			order by Ordinal;

		if @ShouldCopyRoles = 1
			insert into #PermScript (PartName, Definition)
				select	'Role Membership',
						N'alter role ' + quotename(RoleName) + N' add member ' + quotename(MemberName) + N';'
				from #UserRoles
				where Side = 'S'
				order by RoleName, MemberName;
	end
	else
	begin
		-- Load target principal's current permissions/roles when target principal exists.
		if @IsStandaloneScript = 0
		begin
			exec @TargetExecutor	@SideMetaSQL,
									N'@Side char(1), @FilterPrincipalID int, @OverrideGranteeName nvarchar(128), @ShouldCopyOwnership bit, @ShouldCopyRoles bit, @SkipSB bit, @SkipSchemaZ bit, @SkipCdc bit',
									@Side = 'T',
									@FilterPrincipalID = @EffectiveTargetID,
									@OverrideGranteeName = @EffectiveTargetName,
									@ShouldCopyOwnership = 0,
									@ShouldCopyRoles = @ShouldCopyRoles,
									@SkipSB = @SkipSB,
									@SkipSchemaZ = 0,
									@SkipCdc = 0;

			-- Guard target role CONNECT, self-grants, owner-grants, guest role membership, and (cross-DB) canonicalize names to target collation.
			if @IsCrossDb = 0
			begin
				update #UserPermissions
					set SkipRow = 1
				where Side = 'S'
					and (
							(isnull(@EffectiveTargetType, '') = 'R' and ClassID = 0 and PermissionName = N'CONNECT')
							or SecurableOwnerID = @EffectiveTargetID
							or (ClassID = 4 and MajorID = @EffectiveTargetID)
							or GrantorPrincipalID = @EffectiveTargetID
						);

				delete from #UserRoles
				where Side = 'S'
					and (RolePrincipalID = @EffectiveTargetID or @EffectiveTargetID = 2);
			end
			else
			begin
				exec @TargetExecutor	N'
update p
	set SecurableClause = case
							when p.ClassID = 1 and o.object_id is not null then N'' on object::'' + quotename(os.name) + N''.'' + quotename(o.name)
							when p.ClassID = 3 and s.schema_id is not null then N'' on schema::'' + quotename(s.name)
							when p.ClassID = 4 and dp.principal_id is not null then (case dp.type when ''A'' then N'' on application role::'' when ''R'' then N'' on role::'' else N'' on user::'' end + quotename(dp.name))
							when p.ClassID = 6 and t.user_type_id is not null then N'' on type::'' + quotename(ts.name) + N''.'' + quotename(t.name)
							when p.ClassID = 10 and xsc.xml_collection_id is not null then N'' on xml schema collection::'' + quotename(xs.name) + N''.'' + quotename(xsc.name)
							else p.SecurableClause collate database_default
						  end,
		ColumnName = isnull(tc.name, p.ColumnName collate database_default),
		GrantorName = isnull(rdp.name, p.GrantorName collate database_default),
		SkipRow = case
					when isnull(@EffectiveTargetType, '''') = ''R'' and p.ClassID = 0 and p.PermissionName = N''CONNECT'' then 1
					when p.ClassID = 1 and o.object_id is not null and isnull(o.principal_id, os.principal_id) = @EffectiveTargetID then 1
					when p.ClassID = 3 and s.schema_id is not null and s.principal_id = @EffectiveTargetID then 1
					when p.ClassID = 4 and dp.principal_id = @EffectiveTargetID then 1
					when p.ClassID = 4 and dp.principal_id is not null and isnull(dp.owning_principal_id, 1) = @EffectiveTargetID then 1
					when p.ClassID = 6 and t.user_type_id is not null and isnull(t.principal_id, ts.principal_id) = @EffectiveTargetID then 1
					when p.ClassID = 10 and xsc.xml_collection_id is not null and isnull(xsc.principal_id, xs.principal_id) = @EffectiveTargetID then 1
					when p.IsOwnerGrant = 0 and rdp.principal_id = @EffectiveTargetID then 1
					else 0
				  end
from #UserPermissions p
	left join sys.schemas os on p.ClassID = 1 and os.name = p.SecurableSchema collate database_default
	left join sys.all_objects o on p.ClassID = 1 and o.schema_id = os.schema_id and o.name = p.SecurableName collate database_default
	left join sys.columns tc on p.ClassID = 1 and o.object_id is not null and p.ColumnName is not null and tc.object_id = o.object_id and tc.name = p.ColumnName collate database_default
	left join sys.schemas s on p.ClassID = 3 and s.name = p.SecurableName collate database_default
	left join sys.database_principals dp on p.ClassID = 4 and dp.name = p.SecurableName collate database_default
	left join sys.schemas ts on p.ClassID = 6 and ts.name = p.SecurableSchema collate database_default
	left join sys.types t on p.ClassID = 6 and t.schema_id = ts.schema_id and t.name = p.SecurableName collate database_default
	left join sys.schemas xs on p.ClassID = 10 and xs.name = p.SecurableSchema collate database_default
	left join sys.xml_schema_collections xsc on p.ClassID = 10 and xsc.schema_id = xs.schema_id and xsc.name = p.SecurableName collate database_default
	left join sys.database_principals rdp on p.GrantorName is not null and rdp.name = p.GrantorName collate database_default
where p.Side = ''S'';

update r
	set RoleName = tr.name
from #UserRoles r
	inner join sys.database_principals tr on tr.type = ''R'' and tr.name = r.RoleName collate database_default
where r.Side = ''S'';

delete r
from #UserRoles r
	left join sys.database_principals tr on tr.type = ''R'' and tr.name = r.RoleName collate database_default
where r.Side = ''S''
	and (@EffectiveTargetID = 2 or tr.principal_id = @EffectiveTargetID);',
										N'@EffectiveTargetID int, @EffectiveTargetType char(1)',
										@EffectiveTargetID = @EffectiveTargetID,
										@EffectiveTargetType = @EffectiveTargetType;
			end;
		end;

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
							when 'DENY' then N' cascade'
							else N''
						end
						+ iif(IsOwnerGrant = 0 and GrantorName is not null, N' as ' + quotename(GrantorName), N'')
						+ N';'
				from #UserPermissions
				where Side = 'S'
					and SkipRow = 0
				order by ClassID, MajorID, MinorID,
					case StateDesc when 'GRANT_WITH_GRANT_OPTION' then 1 when 'GRANT' then 2 when 'DENY' then 3 else 4 end,
					GrantorPrincipalID, PermissionName, Ordinal;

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
			declare	@SourceHasConnect bit = iif(exists (select 1 from #UserPermissions where Side = 'S' and SkipRow = 0 and ClassID = 0 and PermissionName = N'CONNECT'), 1, 0),
					@SourceHasPlainGrantConnect bit = iif(exists (select 1 from #UserPermissions where Side = 'S' and SkipRow = 0 and ClassID = 0 and PermissionName = N'CONNECT' and StateDesc = N'GRANT' and IsOwnerGrant = 1), 1, 0),
					@TargetHasPlainGrantConnect bit = iif(exists (select 1 from #UserPermissions where Side = 'T' and ClassID = 0 and PermissionName = N'CONNECT' and StateDesc = N'GRANT' and IsOwnerGrant = 1), 1, 0),
					@TargetHasAnyGrantConnect bit = iif(exists (select 1 from #UserPermissions where Side = 'T' and ClassID = 0 and PermissionName = N'CONNECT' and StateDesc in (N'GRANT', N'GRANT_WITH_GRANT_OPTION')), 1, 0);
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
												and s.RoleName collate Latin1_General_100_BIN2 = t.RoleName collate Latin1_General_100_BIN2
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

			if @TargetHasAnyGrantConnect = 1 and @KeepPlainConnect = 0 and @SourceHasConnect = 0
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
							when 'DENY' then N' cascade'
							else N''
						end
						+ iif(IsOwnerGrant = 0 and GrantorName is not null, N' as ' + quotename(GrantorName), N'')
						+ N';'
				from #UserPermissions
				where Side = 'S'
					and SkipRow = 0
					and not (@KeepPlainConnect = 1 and ClassID = 0 and PermissionName = N'CONNECT' and StateDesc = N'GRANT' and IsOwnerGrant = 1)
				order by ClassID, MajorID, MinorID,
					case StateDesc when 'GRANT_WITH_GRANT_OPTION' then 1 when 'GRANT' then 2 when 'DENY' then 3 else 4 end,
					GrantorPrincipalID, PermissionName, Ordinal;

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
												and t.RoleName collate Latin1_General_100_BIN2 = s.RoleName collate Latin1_General_100_BIN2
										)
					order by s.RoleName;
		end
		else
		begin
			create table #MergedPerms(
										ClassID tinyint not null, SecurableClause nvarchar(600) not null, ColumnName nvarchar(128), ColumnKey nvarchar(128) not null,
										EffectiveGrantorName nvarchar(128), GrantorKey nvarchar(128) not null, PermissionName nvarchar(128) not null,
										TargetState nvarchar(60), SourceState nvarchar(60), MergedState nvarchar(60) not null, ObjMergedState nvarchar(60)
									);

			;with Normalized as
			(
				select	Side,
						ClassID,
						SecurableClause,
						ColumnName,
						isnull(ColumnName, N'') ColumnKey,
						case when IsOwnerGrant = 1 then null else GrantorName end EffectiveGrantorName,
						case when IsOwnerGrant = 1 then N'' else isnull(GrantorName, N'') end GrantorKey,
						PermissionName,
						StateDesc
				from #UserPermissions
				where SkipRow = 0
			),
			Combined as
			(
				select	ClassID,
						SecurableClause collate Latin1_General_100_BIN2 SecurableClause,
						max(ColumnName) ColumnName,
						ColumnKey collate Latin1_General_100_BIN2 ColumnKey,
						max(EffectiveGrantorName) EffectiveGrantorName,
						GrantorKey collate Latin1_General_100_BIN2 GrantorKey,
						PermissionName,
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
				group by ClassID, SecurableClause collate Latin1_General_100_BIN2, ColumnKey collate Latin1_General_100_BIN2, GrantorKey collate Latin1_General_100_BIN2, PermissionName
			),
			ObjLevel as
			(
				select	SecurableClause,
						GrantorKey,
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
					and ColumnKey = N''
			),
			Resolved as
			(
				select	c.ClassID,
						c.SecurableClause,
						c.ColumnName,
						c.ColumnKey,
						c.EffectiveGrantorName,
						c.GrantorKey,
						c.PermissionName,
						c.TargetState,
						c.SourceState,
						o.ObjMergedState,
						case
							when c.TargetState = N'DENY' or c.SourceState = N'DENY' then N'DENY'
							when c.TargetState = N'GRANT_WITH_GRANT_OPTION' or c.SourceState = N'GRANT_WITH_GRANT_OPTION' then N'GRANT_WITH_GRANT_OPTION'
							when c.TargetState = N'GRANT' or c.SourceState = N'GRANT' then N'GRANT'
							when c.ClassID = 1 and c.ColumnKey <> N'' and c.TargetState = N'REVOKE' and c.SourceState = N'REVOKE' then N'REVOKE'
							when c.ClassID = 1 and c.ColumnKey <> N'' and c.TargetState = N'REVOKE' and c.SourceState is null and isnull(o.SourceHasObjGrant, 0) = 1 then N'CLEAR_REVOKE'
							when c.ClassID = 1 and c.ColumnKey <> N'' and c.TargetState = N'REVOKE' and c.SourceState is null then N'REVOKE'
							when c.ClassID = 1 and c.ColumnKey <> N'' and c.TargetState is null and c.SourceState = N'REVOKE' and isnull(o.TargetHasObjGrant, 0) = 0 then N'REVOKE'
						end MergedState
				from Combined c
					left join ObjLevel o on c.ClassID = 1
						and o.SecurableClause = c.SecurableClause
						and o.GrantorKey = c.GrantorKey
						and o.PermissionName = c.PermissionName
			)
			insert into #MergedPerms(
										ClassID, SecurableClause, ColumnName, ColumnKey,
										EffectiveGrantorName, GrantorKey, PermissionName,
										TargetState, SourceState, MergedState, ObjMergedState
									)
				select	ClassID, SecurableClause, ColumnName, ColumnKey,
						EffectiveGrantorName, GrantorKey, PermissionName,
						TargetState, SourceState, MergedState, ObjMergedState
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
							when m.MergedState = N'DENY' then N' cascade'
							else N''
						end
						+ iif(m.GrantorKey <> N'' and m.EffectiveGrantorName is not null, N' as ' + quotename(m.EffectiveGrantorName), N'')
						+ N';'
				from #MergedPerms m
				where (m.MergedState = N'DENY' and isnull(m.TargetState, N'') <> N'DENY')
					or (m.MergedState = N'GRANT_WITH_GRANT_OPTION' and isnull(m.TargetState, N'') <> N'GRANT_WITH_GRANT_OPTION')
					or (m.MergedState = N'GRANT' and m.TargetState is null)
					or (m.MergedState = N'REVOKE' and m.TargetState is null)
					or m.MergedState = N'CLEAR_REVOKE'
				order by m.ClassID,
					m.SecurableClause collate Latin1_General_100_BIN2,
					iif(m.ColumnKey = N'', 0, 1),
					m.ColumnKey collate Latin1_General_100_BIN2,
					case m.MergedState when N'GRANT_WITH_GRANT_OPTION' then 1 when N'GRANT' then 2 when N'CLEAR_REVOKE' then 2 when N'DENY' then 3 else 4 end,
					m.GrantorKey collate Latin1_General_100_BIN2,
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
												and t.RoleName collate Latin1_General_100_BIN2 = s.RoleName collate Latin1_General_100_BIN2
										)
					order by s.RoleName;
		end;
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

	declare	@SQL nvarchar(max), @PartName varchar(40),
			@AllowContinue bit = iif(@IsAllPrincipals = 1 or @IsCrossDb = 1, @IsContinue, 0);

	declare cPermSteps cursor local static forward_only read_only for
		select	PartName, Definition
		from #PermScript
		order by Ordinal;
	open cPermSteps;
	fetch next from cPermSteps into @PartName, @SQL;
	while @@fetch_status = 0
	begin
		if @AllowContinue = 1
		begin
			begin try
				exec @TargetExecutor @SQL;
			end try
			begin catch
				if xact_state() <> -1
					print N'Warning [z.usp_CopyUserPermission - ' + @PartName + N']: ' + z.fn_GetFullErrorMessage();
				else
					throw;
			end catch;
		end
		else
			exec @TargetExecutor @SQL;

		fetch next from cPermSteps into @PartName, @SQL;
	end;
	close cPermSteps;
	deallocate cPermSteps;
end
go
