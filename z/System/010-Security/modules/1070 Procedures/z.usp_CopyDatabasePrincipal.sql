/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/010-Security/modules/1070%20Procedures/z.usp_CopyDatabasePrincipal.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/010-Security/docs/reference/z.usp_CopyDatabasePrincipal.md

Scripts or copies user-defined database roles, supported database users (login-mapped SQL
and Windows users/groups, WITHOUT LOGIN, and external provider users), role memberships,
and explicit role/schema ownership from a source database to a target database. Skips
orphaned SQL users, contained password users, application roles, and certificate/key users
with informational messages.
*/
create or alter procedure z.usp_CopyDatabasePrincipal
(
	@SourceDatabaseName nvarchar(max) = null,
	@TargetDatabaseName nvarchar(max) = null,
	@PrincipalName nvarchar(258) = null,
	@CopyRoleMembership bit = 1,
	@CopySchemaOwnership bit = 1,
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
			@ShouldCopyRoles bit = isnull(@CopyRoleMembership, 1),
			@ShouldCopySchemaOwner bit = isnull(@CopySchemaOwnership, 1),
			@CleanPrincipal nvarchar(258) = nullif(trim(@PrincipalName), N'');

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

	if @ExcludeSchemaZ is null
	begin
		if db_id(@SourceDatabase) = db_id()
			select	@HasSchemaZ = 1;
		else
			exec @SourceExec	N'select @HasSchemaZ = iif(object_id(N''z.Systems'', N''U'') is not null, 1, 0);',
								N'@HasSchemaZ bit output',
								@HasSchemaZ = @HasSchemaZ output;
	end;
	declare	@SkipSchemaZ bit = isnull(@ExcludeSchemaZ, @HasSchemaZ),
			@SkipCdc bit = iif(@CleanPrincipal is null and exists (select 1 from sys.databases where database_id = db_id(@SourceDatabase) and is_cdc_enabled = 1), 1, 0);

	create table #Principals(
								PrincipalID int not null primary key, PrincipalName nvarchar(128) not null, PrincipalType char(1) not null,
								AuthType int not null, DefaultSchema nvarchar(128), LoginName nvarchar(128),
								OwningPrincipalName nvarchar(128), IsSkipped bit not null default (0), SkipReason nvarchar(200)
							);
	create table #RoleMembers (RoleName nvarchar(128) not null, MemberName nvarchar(128) not null, MemberPrincipalID int not null);
	create table #RoleOwners (RoleName nvarchar(128) not null, OwnerName nvarchar(128) not null, OwnerPrincipalID int not null);
	create table #SchemaOwners (SchemaName nvarchar(128) not null, OwnerName nvarchar(128) not null, OwnerPrincipalID int not null);
	create table #Script (Ordinal int identity(1, 1) not null primary key, PartName varchar(40) not null, Definition nvarchar(max) not null);

	declare	@MetaSQL nvarchar(max) = N'
declare	@UnquotedPrincipal nvarchar(128) = iif(left(@CleanPrincipal, 1) = N''['' and right(@CleanPrincipal, 1) = N'']'', parsename(@CleanPrincipal, 1), null);

insert into #Principals(
							PrincipalID, PrincipalName, PrincipalType, AuthType,
							DefaultSchema, LoginName, OwningPrincipalName, IsSkipped, SkipReason
						)
	select	dp.principal_id,
			dp.name,
			dp.type,
			dp.authentication_type,
			dp.default_schema_name,
			sp.name,
			case when dp.type = ''R'' and dp.owning_principal_id is not null and dp.owning_principal_id <> 1 then user_name(dp.owning_principal_id) end,
			case
				when dp.type = ''A'' then 1
				when dp.type in (''C'', ''K'') then 1
				when dp.authentication_type = 2 then 1
				when dp.type = ''S'' and dp.authentication_type = 1 and sp.sid is null then 1
				when dp.type in (''U'', ''G'') and dp.authentication_type = 1 and sp.sid is null then 1
				else 0
			end,
			case
				when dp.type = ''A'' then N''Application roles are not supported''
				when dp.type in (''C'', ''K'') then N''Certificate/asymmetric-key mapped users are not supported''
				when dp.authentication_type = 2 then N''Contained database users with passwords are not supported''
				when dp.type in (''S'', ''U'', ''G'') and dp.authentication_type = 1 and sp.sid is null then N''Orphaned user (matching server login not found)''
			end
	from sys.database_principals dp
		left join sys.server_principals sp on sp.sid = dp.sid and dp.sid is not null
	where dp.principal_id > 4
		and dp.is_fixed_role = 0
		and dp.name not in (N''dbo'', N''guest'', N''INFORMATION_SCHEMA'', N''sys'')
		and (@SkipCdc = 0 or dp.name <> N''cdc'')
		and (@CleanPrincipal is null or dp.name = isnull(@UnquotedPrincipal, @CleanPrincipal))
	order by iif(dp.type = ''R'', 0, 1), dp.name;

if @ShouldCopyRoles = 1
	insert into #RoleMembers (RoleName, MemberName, MemberPrincipalID)
		select	r.name, m.name, m.principal_id
		from sys.database_role_members rm
			inner join sys.database_principals r on r.principal_id = rm.role_principal_id
			inner join sys.database_principals m on m.principal_id = rm.member_principal_id
		where m.principal_id > 4
			and (@SkipCdc = 0 or (r.name <> N''cdc'' and m.name <> N''cdc''))
			and (@CleanPrincipal is null or m.name = isnull(@UnquotedPrincipal, @CleanPrincipal))
		order by r.name, m.name;

if @ShouldCopySchemaOwner = 1
begin
	insert into #RoleOwners (RoleName, OwnerName, OwnerPrincipalID)
		select	r.name, o.name, o.principal_id
		from sys.database_principals r
			inner join sys.database_principals o on o.principal_id = r.owning_principal_id
			left join sys.server_principals osp on osp.sid = o.sid and o.sid is not null
		where r.type = ''R''
			and r.principal_id > 4
			and r.is_fixed_role = 0
			and r.owning_principal_id is not null
			and r.owning_principal_id <> 1
			and (@SkipCdc = 0 or (r.name <> N''cdc'' and o.name <> N''cdc''))
			and (
					@CleanPrincipal is null
					or r.name = isnull(@UnquotedPrincipal, @CleanPrincipal)
					or o.name = isnull(@UnquotedPrincipal, @CleanPrincipal)
				)
			and not (
						o.type = ''A''
						or o.type in (''C'', ''K'')
						or o.authentication_type = 2
						or (o.type in (''S'', ''U'', ''G'') and o.authentication_type = 1 and osp.sid is null)
					)
		order by r.name;

	insert into #SchemaOwners (SchemaName, OwnerName, OwnerPrincipalID)
		select	s.name, p.name, p.principal_id
		from sys.schemas s
			inner join sys.database_principals p on p.principal_id = s.principal_id
			left join sys.server_principals psp on psp.sid = p.sid and p.sid is not null
		where s.schema_id > 4
			and s.schema_id < 16384
			and s.principal_id <> 1
			and (@SkipSchemaZ = 0 or s.name <> N''z'')
			and (@SkipCdc = 0 or s.name <> N''cdc'')
			and (@CleanPrincipal is null or p.name = isnull(@UnquotedPrincipal, @CleanPrincipal))
			and not (
						p.type = ''A''
						or p.type in (''C'', ''K'')
						or p.authentication_type = 2
						or (p.type in (''S'', ''U'', ''G'') and p.authentication_type = 1 and psp.sid is null)
					)
		order by s.name;
end;';

	exec @SourceExec	@MetaSQL,
						N'@CleanPrincipal nvarchar(258), @ShouldCopyRoles bit, @ShouldCopySchemaOwner bit, @SkipSchemaZ bit, @SkipCdc bit',
						@CleanPrincipal = @CleanPrincipal,
						@ShouldCopyRoles = @ShouldCopyRoles,
						@ShouldCopySchemaOwner = @ShouldCopySchemaOwner,
						@SkipSchemaZ = @SkipSchemaZ,
						@SkipCdc = @SkipCdc;

	if exists (select 1 from #Principals where IsSkipped = 1)
	begin
		declare	@SkipMsg nvarchar(max);
		declare cSkip cursor local static forward_only read_only for
			select	N'Skipping database principal ' + quotename(PrincipalName) + N': ' + SkipReason + N'.'
			from #Principals
			where IsSkipped = 1
			order by PrincipalName;
		open cSkip;
		fetch next from cSkip into @SkipMsg;
		while @@fetch_status = 0
		begin
			print @SkipMsg;
			fetch next from cSkip into @SkipMsg;
		end;
		close cSkip;
		deallocate cSkip;
	end;

	-- 1. User-defined roles (idempotent).
	insert into #Script (PartName, Definition)
		select	'Role',
				N'if database_principal_id(N''' + replace(PrincipalName, N'''', N'''''')
				+ N''') is null create role ' + quotename(PrincipalName) + N';'
		from #Principals
		where PrincipalType = 'R'
			and IsSkipped = 0
		order by PrincipalName;

	-- 2. Supported database users (idempotent).
	insert into #Script (PartName, Definition)
		select	'User',
				N'if database_principal_id(N''' + replace(PrincipalName, N'''', N'''''')
				+ N''') is null create user ' + quotename(PrincipalName)
				+ case
					when AuthType = 0 then N' without login'
					when AuthType = 3 then N''
					when AuthType = 4 or PrincipalType in ('E', 'X') then N' from external provider'
					else N' for login ' + quotename(isnull(LoginName, PrincipalName))
				  end
				+ case when DefaultSchema is not null then N' with default_schema = ' + quotename(DefaultSchema) else N'' end
				+ N';'
		from #Principals
		where PrincipalType in ('S', 'U', 'G', 'E', 'X')
			and IsSkipped = 0
		order by PrincipalName;

	-- 3. Role memberships (clean unguarded, skipping skipped members).
	insert into #Script (PartName, Definition)
		select	'Role Membership',
				N'alter role ' + quotename(rm.RoleName) + N' add member ' + quotename(rm.MemberName) + N';'
		from #RoleMembers rm
		where not exists (select 1 from #Principals p where p.PrincipalID = rm.MemberPrincipalID and p.IsSkipped = 1)
		order by rm.RoleName, rm.MemberName;

	-- 4. Explicit role ownership (clean unguarded).
	if @ShouldCopySchemaOwner = 1
		insert into #Script (PartName, Definition)
			select	'Role Ownership',
					N'alter authorization on role::' + quotename(ro.RoleName) + N' to ' + quotename(ro.OwnerName) + N';'
			from #RoleOwners ro
			order by ro.RoleName;

	-- 5. Explicit schema ownership (clean unguarded).
	insert into #Script (PartName, Definition)
		select	'Schema Ownership',
				N'alter authorization on schema::' + quotename(so.SchemaName) + N' to ' + quotename(so.OwnerName) + N';'
		from #SchemaOwners so
		where not exists (select 1 from #Principals p where p.PrincipalID = so.OwnerPrincipalID and p.IsSkipped = 1)
		order by so.SchemaName;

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
				print N'Warning [z.usp_CopyDatabasePrincipal - ' + @PartName + N']: ' + z.fn_GetFullErrorMessage();
			else
				throw;
		end catch;
		fetch next from cSteps into @PartName, @SQL;
	end;
	close cSteps;
	deallocate cSteps;
end
go
