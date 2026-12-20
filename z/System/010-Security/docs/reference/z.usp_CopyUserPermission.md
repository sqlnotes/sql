# z.usp_CopyUserPermission

[Security](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_CopyUserPermission.sql)

## Purpose and behavior

Copies explicit database-scoped permissions (`sys.database_permissions` across database, object/column, schema, database principal, assembly, type, XML schema collection, Service Broker, full-text, key/certificate, search property list, external language, and database scoped credential securables), optional database role memberships (`sys.database_role_members`), and optional explicit ownership (`ALTER AUTHORIZATION`) within `@DatabaseName` or across databases to `@TargetDatabaseName`. Accepts both database users and user-defined database roles.

## Operating modes and option matrix

| Mode | `@ReplaceExisting = 0` *(Additive, default)* | `@ReplaceExisting = 1` *(Exact Replace)* | `@CopyOwnership = 0` *(default)* | `@CopyOwnership = 1` *(`ALTER AUTHORIZATION`)* |
| --- | --- | --- | --- | --- |
| **Same-DB, Single Principal** (`@SourceUser` set, `@TargetDatabaseName` null or same DB) | Allowed — merges source perms & roles onto `@TargetUser` | Allowed — drops target-only roles, revokes target perms, replays source | Allowed | Rejected (`50000`) — would transfer ownership and wipe other principals' perms |
| **Cross-DB, Single Principal** (`@SourceUser` set, `@TargetDatabaseName` differs) | Allowed — merges source perms & roles onto target principal | Allowed — drops target-only roles, revokes target perms, replays source | Allowed | Rejected (`50000`) — `ALTER AUTHORIZATION` wipes other principals' perms on Target |
| **Cross-DB / Preview, All Principals** (`@SourceUser = null`) | Allowed — copies all eligible principals' perms & roles | Rejected (`50000`) — bulk wipe of all principals is disallowed | Allowed | Allowed — safe because all principals' perms replay right after `ALTER AUTHORIZATION` |

Two copy modes are controlled by `@ReplaceExisting` (in single-principal same-DB and cross-DB modes):

- **Additive mode (`@ReplaceExisting = 0`, default)**: Keeps `@TargetUser`'s existing permissions and role memberships and adds those held by `@SourceUser`. When both principals define a state for the same `(securable, column, grantor, permission)`:
  - `DENY` always takes precedence over `GRANT` and `GRANT ... WITH GRANT OPTION` (always emitting `DENY ... CASCADE`).
  - `GRANT ... WITH GRANT OPTION` upgrades an existing `GRANT` (and is never downgraded by a plain `GRANT`).
  - Column-level `REVOKE` exclusions on `@SourceUser` are preserved when adding a new object-level grant, while existing target column access is preserved and target column exclusions are cleared when `@SourceUser` grants the full object.
- **Replace mode (`@ReplaceExisting = 1`)**: Makes `@TargetUser`'s permissions and (when `@CopyRoleMembership = 1`) role memberships match `@SourceUser` by dropping target-only role memberships, revoking existing target permissions (`CASCADE`, preserving `AS [Grantor]`), and applying `@SourceUser`'s permissions and missing role memberships. When `@SourceUser` has no database `CONNECT` permission (for example, when copying from a custom role or a `WITHOUT LOGIN` user), `@TargetUser`'s existing plain `GRANT CONNECT` is preserved (a target `GRANT CONNECT WITH GRANT OPTION` or delegated `GRANT CONNECT` is replaced with plain `GRANT CONNECT`, while a target `DENY CONNECT` is revoked).

`@ShowPlan = 1` previews the ordered statement plan without applying changes and supports generating standalone scripts to copy and run in other databases:
- When `@TargetUser` is `null` (defaults to `@SourceUser`), matches `@SourceUser`, or does not exist in `@DatabaseName`, `@ShowPlan = 1` emits `@SourceUser`'s full permissions and role memberships targeting `@TargetUser` with no target revokes or role drops.
- When `@TargetUser` exists in `@DatabaseName` and differs from `@SourceUser`, `@ShowPlan = 1` returns the exact execution plan that `@ShowPlan = 0` would apply.

When `@ShowPlan = 0`, `@TargetUser` must exist in `@DatabaseName`, and copying a principal to itself is a no-op. The procedure does not start, commit, or roll back transactions: any execution error terminates immediately and propagates to the caller, who owns any surrounding transaction boundary.

## Parameters and defaults

```text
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
```

- `@SourceUser`: Existing database user (including `guest`) or user-defined database role (or `public`) in `@DatabaseName` (unquoted or bracketed), or `null` to copy/script all eligible principals across databases (requires `@TargetDatabaseName` when `@ShowPlan = 0`, and `@TargetUser` must be `null`). Built-in implicit-permission principals (`dbo`, `INFORMATION_SCHEMA`, `sys`), fixed database roles, and application roles are rejected.
- `@TargetUser`: Database user or user-defined database role (unquoted or bracketed). Required to exist in `@DatabaseName` in same-database mode when `@ShowPlan = 0`. In cross-database mode (`@TargetDatabaseName` differs from `@DatabaseName`), defaults to `@SourceUser`.
- `@ReplaceExisting`: `0` (default) for additive merge; `1` for exact replace (supported in single-principal same-database and cross-database modes; rejected when `@SourceUser is null`).
- `@CopyRoleMembership`: `1` (default) to copy database role memberships; `0` to copy explicit permissions only.
- `@ShowPlan`, `@PlanJson`: `@ShowPlan` accepts `0` (execute), `1` (return `(Ordinal, PartName, Definition)` and populate `@PlanJson`), or `2` (populate `@PlanJson` only with zero result sets).
- `@DatabaseName`: Source database on the same SQL Server instance (`null` defaults to the current database).
- `@TargetDatabaseName`: Optional target database on the same SQL Server instance for cross-database permission and ownership copying (`null` targets `@DatabaseName`).
- `@ExcludeServiceBroker`: `1` (default) excludes Service Broker permission classes and queues.
- `@CopyOwnership`: `1` emits explicit `ALTER AUTHORIZATION` statements for non-default owners before grants when `@SourceUser is null` (`0` default; rejected when `@SourceUser` is specified).
- `@ContinueOnError`: `1` (default) catches per-statement execution errors and prints warnings in cross-database/all-principal mode; `0` rethrows immediately.
- `@ExcludeSchemaZ`: `null` auto-skips schema `z` securables in cross-database/all-principal mode when Schema Z is installed in `@DatabaseName`.

## Results, permissions, and limits

Returns `(Ordinal, PartName, Definition)` when `@ShowPlan = 1`; emits no result sets when `@ShowPlan = 0`. Callers need permissions to view metadata on `@SourceUser` and administrative permissions (such as `db_owner` or `CONTROL` / `ALTER ANY ROLE`) in `@DatabaseName` to grant, deny, revoke, and alter role memberships.

- **Transactions**: Caller-managed. Wrap calls in an explicit transaction if atomic rollback is required on mid-copy failure.
- **Session settings**: Assumes standard SQL Server session defaults (`SET ROWCOUNT 0`, `SET ANSI_NULL_DFLT_ON ON`).
- **Role and owner guards**: When `@TargetUser` is a database role, database `CONNECT` permissions are skipped (SQL Server forbids `CONNECT` on roles) and self-role membership is skipped. When `@TargetUser` exists in `@DatabaseName`, source permissions on securables owned by `@TargetUser`, permissions on `@TargetUser` itself (`DATABASE_PRINCIPAL`), and permissions delegated by `@TargetUser` (`grantor_principal_id = @TargetPrincipalID`) are skipped to avoid SQL Server self-grant/owner errors.
- **Indirect circular role membership**: Direct self-membership is skipped; indirect circular role chains fail natively in SQL Server.

## Dependencies

Native dependencies: `sys.all_objects`, `sys.assemblies`, `sys.asymmetric_keys`, `sys.certificates`, `sys.database_permissions`, `sys.database_principals`, `sys.database_role_members`, `sys.database_scoped_credentials`, `sys.databases`, `sys.external_languages`, `sys.fulltext_catalogs`, `sys.fulltext_stoplists`, `sys.registered_search_property_lists`, `sys.remote_service_bindings`, `sys.routes`, `sys.schemas`, `sys.service_contracts`, `sys.service_message_types`, `sys.services`, `sys.sp_executesql`, `sys.symmetric_keys`, `sys.types`, `sys.xml_schema_collections`.

See [architecture](../architecture.md) and [operational limits](../architecture.md#operational-limits-and-troubleshooting) for subsystem-wide constraints.

## Version constraint

`z.usp_CopyUserPermission` references `sys.external_languages` (`external_language_id`, `language`, `principal_id`), available from the minimum supported SQL Server version, 2019 (15.x).
