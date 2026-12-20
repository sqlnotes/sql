# z.usp_CopyObjectPermission

[Security](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_CopyObjectPermission.sql)

## Purpose and behavior

Copies explicit object and column permissions (`sys.database_permissions`, `class = 1`)—and optionally explicit object ownership (`ALTER AUTHORIZATION`)—from `@SourceObject` to `@TargetObject` within `@DatabaseName` (defaulting to the current database). Supports any schema-scoped object (`tables`, `views`, `stored procedures`, `functions`, `sequences`, `synonyms`, `queues`).

Two copy modes are controlled by `@ReplaceExisting`:

- **Additive mode (`@ReplaceExisting = 0`, default)**: Keeps `@TargetObject`'s existing permissions and adds permissions present on `@SourceObject`. When both objects define a state for the same `(principal, grantor, permission, column)`:
  - `DENY` always takes precedence over `GRANT` and `GRANT ... WITH GRANT OPTION`.
  - `GRANT ... WITH GRANT OPTION` upgrades an existing `GRANT` (and is never downgraded by a plain `GRANT`).
  - Column-level `REVOKE` exclusions on `@SourceObject` are preserved when adding a new object-level grant, while existing target column access is preserved and target column exclusions are cleared when `@SourceObject` grants the full object.
  - When `@CopyOwnership = 1` and owners differ, `@TargetObject`'s existing permissions are captured before `ALTER AUTHORIZATION` and replayed together with `@SourceObject`'s permissions under the new owner.
- **Replace mode (`@ReplaceExisting = 1`)**: Makes `@TargetObject`'s permissions match `@SourceObject` exactly by revoking existing target permissions in reverse delegation order, syncing ownership (when `@CopyOwnership` is `null` or `1`), and replaying `@SourceObject`'s permissions in delegation-chain order (preserving delegated grantors via `AS [Grantor]`, `WITH GRANT OPTION`, `DENY`, and column-level `REVOKE ... CASCADE`). Ideal for preparing a replacement table before `z.usp_SwapTable` or `z.usp_SwapTables`.

Copying an object to itself is a no-op. The procedure does not start, commit, or roll back transactions: any execution error terminates immediately and propagates to the caller, who owns any surrounding transaction boundary.

## Parameters and defaults

```text
@SourceObject nvarchar(max),
@TargetObject nvarchar(max) = null,
@ReplaceExisting bit = 0,
@CopyOwnership bit = null,
@ShowPlan tinyint = 0,
@DatabaseName nvarchar(max) = null,
@TargetDatabaseName nvarchar(max) = null,
@PlanJson nvarchar(max) = null output
```

- `@SourceObject`, `@TargetObject`: One- or two-part names of schema-scoped objects. In cross-database mode (`@TargetDatabaseName` differs from `@DatabaseName`), `@TargetObject` defaults to `@SourceObject`.
- `@ReplaceExisting`: `0` (default) for additive merge; `1` for exact replace.
- `@CopyOwnership`: `null` (default) resolves to `1` when `@ReplaceExisting = 1` and `0` when `@ReplaceExisting = 0`. Explicit `1` copies explicit ownership (`to [<Owner>]` or `to schema owner`); explicit `0` leaves target ownership unchanged.
- `@ShowPlan`, `@PlanJson`: `@ShowPlan` accepts `0` (execute), `1` (return `(Ordinal, PartName, Definition)` and populate `@PlanJson`), or `2` (populate `@PlanJson` only with zero result sets).
- `@DatabaseName`: Source database on the same SQL Server instance (`null` defaults to the current database).
- `@TargetDatabaseName`: Optional target database on the same SQL Server instance (`null` targets `@DatabaseName`).

## Results, permissions, and limits

Returns `(Ordinal, PartName, Definition)` when `@ShowPlan = 1`; emits no result sets when `@ShowPlan = 0`. Callers need permissions to view metadata on `@SourceObject` and `CONTROL` / `TAKE OWNERSHIP` (or `db_owner`) on `@TargetObject` when applying delegated grants or changing ownership.

- **Transactions**: Caller-managed. Wrap calls in an explicit transaction if atomic rollback is required on mid-copy failure.
- **Session settings**: Assumes standard SQL Server session defaults (`SET ROWCOUNT 0`, `SET ANSI_NULL_DFLT_ON ON`).
- **Column-level permissions**: Mapped by column name using case-sensitive (`Latin1_General_100_BIN2`) matching; if `@TargetObject` lacks a referenced column, execution fails natively. On case-insensitive databases, callers are responsible for keeping column casing consistent between `@SourceObject` and `@TargetObject`.
- **Additive ownership transfer with denied delegator**: In additive mode with `@CopyOwnership = 1`, if `@SourceObject` denies a principal that holds delegated downstream grants on `@TargetObject`, replaying the invalidated downstream grant fails natively.

## Dependencies

Native dependencies: `sys.databases`, `sys.objects`, `sys.schemas`, `sys.database_permissions`, `sys.sp_executesql`.

See [architecture](../architecture.md) and [operational limits](../architecture.md#operational-limits-and-troubleshooting) for subsystem-wide constraints.
