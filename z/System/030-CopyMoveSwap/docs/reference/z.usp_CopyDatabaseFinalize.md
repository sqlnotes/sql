# z.usp_CopyDatabaseFinalize

[CopyMoveSwap](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_CopyDatabaseFinalize.sql)

## Purpose and behavior

Finalizes a `CopyDatabase` campaign outside any caller transaction in two phases:

- **Operational requirement — no concurrent source writes**: `z.usp_CopyDatabaseFinalize` does **not** acquire source table locks. The caller must ensure no concurrent writes occur on `@SourceDatabaseName` while `Finalize` runs.
- **Phase A (Data finish — skipped on re-run once already finalized)**:
  1. Validates readiness on all active `'Prepared'` configs (`IsInitializationCompleted = 1`, `ErrorCount = 0`, `CurrentError is null`, `EndDate is not null`, and valid Change Tracking watermark) and rejects if a publication sync is already running (`z.SyncPublication:<PubID>` session semaphore, `@LockTimeout = 0`).
  2. Executes one final `z.usp_SyncPublication (@RaiseError = 1)` delta pass.
  3. Drops campaign-owned temporary `v_<Table>_z_Interface` views/triggers in `@TargetDatabaseName` (verifying each view carries its `TRI_<ViewName>` `INSTEAD OF` trigger), marks configs `IsActive = 0` and `z.SyncProgress.Param5 = N'Finalized'`, and disables the publication (`IsActive = 0`).
- **Phase B (Idempotent metadata finish, strict dependency order)**:
  1. Advance-only table `IDENTITY` synchronization (`z.usp_CopyTableIdentity`).
  2. Database principals, role memberships, and explicit schema/role ownership (`z.usp_CopyDatabasePrincipal`).
  3. XML schema collections (`z.usp_CopyXmlSchemaCollection`), user-defined alias and table types (`z.usp_CopyUserType`), sequences restarted to source exact values (`z.usp_CopySequence @SyncCurrentValue = 1`), and synonyms (`z.usp_CopySynonym`).
  4. `FOREIGN KEY` constraints (`z.usp_CopyForeignKey`, honoring `@WithCheck`).
  5. Dependency-ordered views, functions, stored procedures, indexed views (delegated to `z.usp_CopyIndexedView` at their topological position with mapped filegroups, per-partition compression, and disabled index preservation so `WITH (NOEXPAND)` callers compile), and DML triggers (`z.usp_CopySqlModule @ObjectTypes = N'V,FN,IF,TF,P,TR', @MapFileGroups = 1`). Database-level DDL triggers are excluded (use standalone `z.usp_CopySqlModule @ObjectTypes = N'DDL'` if needed).
  6. `DEFAULT` constraints (`z.usp_CopyDefaultConstraint`) and `CHECK` constraints (`z.usp_CopyCheckConstraint`, honoring `@WithCheck`), deployed after sequences and SQL modules so sequence-backed and UDF-backed constraints succeed on the first pass.
  7. Explicit ownership (`ALTER AUTHORIZATION`) and non-Service-Broker permissions across all securable classes (`z.usp_CopyUserPermission`).
  8. Extended properties (`z.usp_CopyExtendedProperty`, excluding Service Broker and database-level DDL triggers).

## Parameters and defaults

```text
@PublicationID int = null
@PublicationName nvarchar(128) = null
@WithCheck bit = 1
@ContinueOnError bit = 1
@ShowPlan tinyint = 0
@PlanJson nvarchar(max) = null output
```

- `@PublicationID`: Target `CopyDatabase` publication ID.
- `@PublicationName`: Target `CopyDatabase` publication name.
- `@WithCheck`: `1` (default) validates originally trusted enabled CHECK and FK constraints with `WITH CHECK`; `0` uses `WITH NOCHECK`.
- `@ContinueOnError`: `1` (default) catches non-fatal metadata errors during Phase B and prints warnings; `0` rethrows immediately.
- `@ShowPlan`: `0` (default) = execute; `1` = return `(Ordinal, PartName, Definition)` and populate `@PlanJson`; `2` = populate `@PlanJson` only with zero result sets.
- `@PlanJson`: Optional `OUTPUT`. JSON array of planned statements when `@ShowPlan in (1, 2)`.

## Results and side effects

- When `@ShowPlan = 0`: returns no result set, completes Phase A (if `'Prepared'` configs exist), and executes all 8 Phase B metadata deployment steps.
- When `@ShowPlan = 1`: returns one result set (`Ordinal`, `PartName`, `Definition`) covering Phase A and Phase B and populates `@PlanJson` without executing changes.
- When `@ShowPlan = 2`: returns no result set and populates `@PlanJson` without executing changes.
- Throws error `50000` when `@ShowPlan = 0` inside an active or implicit transaction, when the publication is cancelled or not a valid `CopyDatabase` publication, when any `'Prepared'` table is not ready or has an expired Change Tracking watermark, or when another sync holds `z.SyncPublication:<PubID>`.

## Transactions, permissions, and limits

- **Transaction ownership**: Sets `NOCOUNT, XACT_ABORT ON`. Rejects active caller transactions (`@@trancount > 0`) and `IMPLICIT_TRANSACTIONS ON` (`@@options & 2 = 2`) when `@ShowPlan = 0`.
- **Re-runnability caveat**: Safely re-runnable after Phase A completes (skips Phase A and re-runs idempotent Phase B). However, `z.usp_CopySequence (@SyncCurrentValue = 1)` resets target sequences to the source's exact current value, so do not re-run `Finalize` after the target database begins taking live writes.
- **No source locks**: Does not lock source tables during Phase A; callers must stop source writes before running `Finalize`.
- **Permissions**: Requires `db_owner` (or equivalent metadata-read, DDL, security, ownership, and `020-Sync` permissions across source, target, and host databases).

## Example

```sql
-- Stop writes on AppDB first, then preview and run Finalize (@@trancount = 0)
exec z.usp_CopyDatabaseFinalize
	@PublicationName = N'Copy_AppDB_To_AppDB_Copy',
	@ShowPlan = 1;

exec z.usp_CopyDatabaseFinalize
	@PublicationName = N'Copy_AppDB_To_AppDB_Copy',
	@WithCheck = 1,
	@ContinueOnError = 1;
```

## Dependencies

`z.SyncConfig`, `z.SyncConnection`, `z.SyncProgress`, `z.SyncPublication`, `z.usp_AcquireSemaphore`, `z.usp_CopyCheckConstraint`, `z.usp_CopyDatabasePrincipal`, `z.usp_CopyDatabaseResolvePublication`, `z.usp_CopyDefaultConstraint`, `z.usp_CopyExtendedProperty`, `z.usp_CopyForeignKey`, `z.usp_CopySequence`, `z.usp_CopySqlModule`, `z.usp_CopySynonym`, `z.usp_CopyTableIdentity`, `z.usp_CopyUserPermission`, `z.usp_CopyUserType`, `z.usp_CopyXmlSchemaCollection`, `z.usp_ReleaseSemaphore`, `z.usp_SyncPublication`.
