# Security usage

[Security](readme.md) | [Architecture](architecture.md) | [Object reference](reference/readme.md)

## Preview login and permission scripts

The first query scripts `ExampleLogin` under the new name `ExampleLoginCopy`. The second scripts `ExampleUser`'s database permissions and role memberships for `ExampleUserCopy`. Both return SQL text; neither creates a principal or grants a permission.

```sql
select LoginName, LoginType, SQL
from z.fn_BuildQueryCopyLogin(N'ExampleLogin', N'ExampleLoginCopy');

select Ordinal, Type, SQL
from z.fn_BuildQueryCopyUserPermission(N'ExampleUser', N'ExampleUserCopy')
order by Ordinal;
```

These queries return script text. Restrict access to generated SQL login definitions because they include password hashes and the source `SID` (remove or replace `sid = ...` before creating a renamed SQL login on the same instance). Review the [supported login attributes](reference/z.fn_BuildQueryCopyLogin.md) and [permission classes](reference/z.fn_BuildQueryCopyLoginPermission.md) before applying the scripts.

## Copy object permissions

Use `z.usp_CopyObjectPermission` to merge additional permissions from another object (`@ReplaceExisting = 0`, default) or synchronize permissions and explicit ownership exactly (`@ReplaceExisting = 1`, such as before `z.usp_SwapTable`):

```sql
-- Additive merge (keeps target's existing permissions, adds source's, DENY wins on conflict)
exec z.usp_CopyObjectPermission
	@SourceObject = N'dbo.Orders',
	@TargetObject = N'dbo.Orders_Report';

-- Exact replace (revokes target-only permissions, copies ownership and source permissions)
exec z.usp_CopyObjectPermission
	@SourceObject = N'dbo.Orders',
	@TargetObject = N'dbo.Orders_tmp',
	@ReplaceExisting = 1;
```

## Copy user permissions

Use `z.usp_CopyUserPermission` to assign database permissions and role memberships from one user or user-defined role to another within `@DatabaseName` (defaulting to the current database), or preview a standalone script with `@ShowPlan = 1` to copy and run in another database:

```sql
-- Additive merge in another database (keeps target's existing permissions/roles, DENY wins on conflict)
exec z.usp_CopyUserPermission
	@SourceUser = N'AppReader',
	@TargetUser = N'NewAnalyst',
	@DatabaseName = N'ReportingDB';

-- Exact replace (drops target-only roles and revokes target-only permissions, preserving GRANT CONNECT)
exec z.usp_CopyUserPermission
	@SourceUser = N'AppReader',
	@TargetUser = N'ExistingAnalyst',
	@ReplaceExisting = 1,
	@DatabaseName = N'ReportingDB';

-- Generate a standalone script for another database (target user does not need to exist in ReportingDB)
exec z.usp_CopyUserPermission
	@SourceUser = N'AppReader',
	@TargetUser = N'OtherDbUser',
	@ShowPlan = 1,
	@DatabaseName = N'ReportingDB';
```
