# z.usp_CopyUserPermission

[Security](../readme.md) | [Source](../../modules/1070%20Procedures/z.usp_CopyUserPermission.sql)

## Purpose and behavior

Copies explicit database-scoped permissions (`sys.database_permissions` across database, object/column, schema, database principal, assembly, type, XML schema collection, Service Broker, full-text, key/certificate, search property list, external language, and database scoped credential securables) and optionally database role memberships (`sys.database_role_members`) from `@SourceUser` to `@TargetUser` within `@DatabaseName` (defaulting to the current database). Accepts both database users and user-defined database roles.

Two copy modes are controlled by `@ReplaceExisting`:

- **Additive mode (`@ReplaceExisting = 0`, default)**: Keeps `@TargetUser`'s existing permissions and role memberships and adds those held by `@SourceUser`. When both principals define a state for the same `(securable, column, grantor, permission)`:
  - `DENY` always takes precedence over `GRANT` and `GRANT ... WITH GRANT OPTION` (using `DENY ... CASCADE` when overriding a `GRANT ... WITH GRANT OPTION`).
  - `GRANT ... WITH GRANT OPTION` upgrades an existing `GRANT` (and is never downgraded by a plain `GRANT`).
  - Column-level `REVOKE` exclusions on `@SourceUser` are preserved when adding a new object-level grant, while existing target column access is preserved and target column exclusions are cleared when `@SourceUser` grants the full object.
- **Replace mode (`@ReplaceExisting = 1`)**: Makes `@TargetUser`'s permissions and (when `@CopyRoleMembership = 1`) role memberships match `@SourceUser` by dropping target-only role memberships, revoking existing target permissions (`CASCADE`, preserving `AS [Grantor]`), and applying `@SourceUser`'s permissions and missing role memberships. When `@SourceUser` has no database `CONNECT` permission (for example, when copying from a custom role or a `WITHOUT LOGIN` user), `@TargetUser`'s existing plain `GRANT CONNECT` is preserved (a target `GRANT CONNECT WITH GRANT OPTION` is downgraded to plain `GRANT CONNECT`, while a target `DENY CONNECT` is revoked).

`@ShowPlan = 1` previews the ordered statement plan without applying changes and supports generating standalone scripts to copy and run in other databases:
- When `@TargetUser` is `null` (defaults to `@SourceUser`), matches `@SourceUser`, or does not exist in `@DatabaseName`, `@ShowPlan = 1` emits `@SourceUser`'s full permissions and role memberships targeting `@TargetUser` with no target revokes or role drops.
- When `@TargetUser` exists in `@DatabaseName` and differs from `@SourceUser`, `@ShowPlan = 1` returns the exact execution plan that `@ShowPlan = 0` would apply.

When `@ShowPlan = 0`, `@TargetUser` must exist in `@DatabaseName`, and copying a principal to itself is a no-op. The procedure does not start, commit, or roll back transactions: any execution error terminates immediately and propagates to the caller, who owns any surrounding transaction boundary.

## Parameters and defaults

```text
@SourceUser nvarchar(max),
@TargetUser nvarchar(max) = null,
@ReplaceExisting bit = 0,
@CopyRoleMembership bit = 1,
@ShowPlan bit = 0,
@DatabaseName nvarchar(max) = null
```

- `@SourceUser`: Existing database user (including `guest`) or user-defined database role (or `public`) in `@DatabaseName` (unquoted or bracketed). Built-in implicit-permission principals (`dbo`, `INFORMATION_SCHEMA`, `sys`), fixed database roles, and application roles are rejected.
- `@TargetUser`: Database user or user-defined database role (unquoted or bracketed). Required to exist in `@DatabaseName` when `@ShowPlan = 0` (rejecting `public`, `dbo`, `INFORMATION_SCHEMA`, `sys`, fixed database roles, and application roles). When `@ShowPlan = 1`, may be `null` (defaults to `@SourceUser`), equal to `@SourceUser`, or a non-existent principal name (1–128 characters) to generate a standalone script for another database.
- `@ReplaceExisting`: `0` (default) for additive merge; `1` for exact replace.
- `@CopyRoleMembership`: `1` (default) to copy database role memberships; `0` to copy explicit permissions only and leave role memberships unchanged.
- `@ShowPlan`: When `1`, returns the ordered statement plan (`Ordinal`, `PartName`, `Definition`) without applying changes. When `0`, applies changes and emits zero result sets.
- `@DatabaseName`: Optional target database on the same SQL Server instance (unquoted or bracketed; `null` defaults to the current database).

## Results, permissions, and limits

Returns `(Ordinal, PartName, Definition)` when `@ShowPlan = 1`; emits no result sets when `@ShowPlan = 0`. Callers need permissions to view metadata on `@SourceUser` and administrative permissions (such as `db_owner` or `CONTROL` / `ALTER ANY ROLE`) in `@DatabaseName` to grant, deny, revoke, and alter role memberships.

- **Transactions**: Caller-managed. Wrap calls in an explicit transaction if atomic rollback is required on mid-copy failure.
- **Session settings**: Assumes standard SQL Server session defaults (`SET ROWCOUNT 0`, `SET ANSI_NULL_DFLT_ON ON`).
- **Role and owner guards**: When `@TargetUser` is a database role, database `CONNECT` permissions are skipped (SQL Server forbids `CONNECT` on roles) and self-role membership is skipped. When `@TargetUser` exists in `@DatabaseName`, source permissions on securables owned by `@TargetUser`, permissions on `@TargetUser` itself (`DATABASE_PRINCIPAL`), and permissions delegated by `@TargetUser` (`grantor_principal_id = @TargetPrincipalID`) are skipped to avoid SQL Server self-grant/owner errors.
- **Indirect circular role membership**: Direct self-membership is skipped; indirect circular role chains fail natively in SQL Server.

## Dependencies

Native dependencies: `sys.all_objects`, `sys.assemblies`, `sys.asymmetric_keys`, `sys.certificates`, `sys.database_permissions`, `sys.database_principals`, `sys.database_role_members`, `sys.database_scoped_credentials`, `sys.databases`, `sys.external_languages`, `sys.fulltext_catalogs`, `sys.fulltext_stoplists`, `sys.registered_search_property_lists`, `sys.remote_service_bindings`, `sys.routes`, `sys.schemas`, `sys.service_contracts`, `sys.service_message_types`, `sys.services`, `sys.sp_executesql`, `sys.symmetric_keys`, `sys.types`, `sys.xml_schema_collections`.

See [architecture](../architecture.md) and [troubleshooting](../troubleshooting.md) for subsystem-wide constraints.

## Version constraint

`z.usp_CopyUserPermission` references `sys.external_languages` (`external_language_id`, `language`, `principal_id`), available from the minimum supported SQL Server version, 2019 (15.x).
