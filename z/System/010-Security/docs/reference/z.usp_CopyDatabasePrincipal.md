# z.usp_CopyDatabasePrincipal

[Security](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_CopyDatabasePrincipal.sql)

## Purpose and behavior

Scripts or copies database-level security principals from `@SourceDatabaseName` to `@TargetDatabaseName` on the same SQL Server instance:

1. User-defined database roles (`CREATE ROLE`, wrapped in idempotent `database_principal_id(...) is null` checks).
2. Supported database users: `WITHOUT LOGIN`, login-mapped SQL and Windows users/groups (matched by `sys.server_principals.sid`), Windows logins, and external provider users (`FROM EXTERNAL PROVIDER`), preserving `DEFAULT_SCHEMA`.
3. Role memberships (`ALTER ROLE ... ADD MEMBER`, clean unguarded statements) when `@CopyRoleMembership = 1`.
4. Explicit non-`dbo` role ownership and schema ownership (`ALTER AUTHORIZATION`, clean unguarded statements) when `@CopySchemaOwnership = 1`.

Orphaned SQL/Windows users whose matching server login does not exist on the instance, contained database users with passwords, application roles, and certificate/asymmetric-key mapped users are skipped with informational messages rather than failing the batch.

## Parameters and defaults

```text
@SourceDatabaseName nvarchar(max) = null,
@TargetDatabaseName nvarchar(max) = null,
@PrincipalName nvarchar(128) = null,
@CopyRoleMembership bit = 1,
@CopySchemaOwnership bit = 1,
@ExcludeSchemaZ bit = null,
@ContinueOnError bit = 1,
@ShowPlan tinyint = 0,
@PlanJson nvarchar(max) = null output
```

- `@SourceDatabaseName`: Source database on the local instance (`null` defaults to current database).
- `@TargetDatabaseName`: Target database on the local instance (required when `@ShowPlan = 0`; optional when `@ShowPlan in (1, 2)`).
- `@PrincipalName`: Optional single principal name filter.
- `@CopyRoleMembership`: `1` (default) includes fixed and user-defined role memberships.
- `@CopySchemaOwnership`: `1` (default) includes explicit non-`dbo` schema ownership.
- `@ExcludeSchemaZ`: `null` auto-skips schema `z` ownership when Schema Z is installed in source.
- `@ContinueOnError`: `1` (default) catches per-statement execution errors and prints warnings; `0` rethrows immediately.
- `@ShowPlan`, `@PlanJson`: `0` = execute; `1` = return `(Ordinal, PartName, Definition)` and populate `@PlanJson`; `2` = populate `@PlanJson` only with zero result sets.
