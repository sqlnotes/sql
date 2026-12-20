# z.usp_CopyDatabaseCleanup

[CopyMoveSwap](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_CopyDatabaseCleanup.sql)

## Purpose and behavior

Aborts or cleans up an unfinished `CopyDatabase` campaign by dropping **only** campaign-owned temporary `v_<Table>_z_Interface` views/triggers in `@TargetDatabaseName` for unfinalized `'Prepared'` configs, marking those configs `'Cancelled'`, and disabling the campaign's `z.SyncConfig` and `z.SyncPublication` rows.

Execution flow:

1. Validates and resolves the `CopyDatabase` publication via [z.usp_CopyDatabaseResolvePublication](z.usp_CopyDatabaseResolvePublication.md).
2. Identifies configs in `LifecycleState = N'Prepared'` whose target view exists and carries its matching `TRI_<ViewName>` `INSTEAD OF` trigger.
3. For each config in `ConfigID` order, acquires the `z.Sync:<ConfigID>` semaphore (`@LockTimeout = -1`, using `'Transaction'` when `@@trancount > 0` or `'Session'` when `@@trancount = 0`), drops the campaign-owned temporary interface view if the config is still `'Prepared'`, sets `z.SyncConfig.IsActive = 0`, sets `z.SyncProgress.Param5 = N'Cancelled'`, and releases `'Session'` semaphores immediately (and in `CATCH` on error).
4. Disables `z.SyncPublication` (`IsActive = 0`).

## Parameters and defaults

```text
@PublicationID int = null
@PublicationName nvarchar(128) = null
@ShowPlan tinyint = 0
@PlanJson nvarchar(max) = null output
```

- `@PublicationID`: Target `CopyDatabase` publication ID.
- `@PublicationName`: Target `CopyDatabase` publication name.
- `@ShowPlan`: `0` (default) = execute; `1` = return `(Ordinal, PartName, Definition)` and populate `@PlanJson`; `2` = populate `@PlanJson` only with zero result sets.
- `@PlanJson`: Optional `OUTPUT`. JSON array of planned statements when `@ShowPlan in (1, 2)`.

## Results and side effects

- When `@ShowPlan = 0`: returns no result set, drops only campaign-owned temporary `v_<Table>_z_Interface` views/triggers for `'Prepared'` configs, sets targeted configs `IsActive = 0` / `Param5 = N'Cancelled'`, and disables the publication.
- When `@ShowPlan = 1`: returns one result set (`Ordinal`, `PartName`, `Definition`) and populates `@PlanJson` without locking or mutating state.
- When `@ShowPlan = 2`: returns no result set and populates `@PlanJson` without locking or mutating state.
- Never drops target tables, never deletes `020-Sync` metadata history, and never disables database- or table-level Change Tracking.

## Transactions, permissions, and limits

- **Transaction ownership**: Sets `NOCOUNT, XACT_ABORT ON`. May be called either outside a transaction (`@@trancount = 0`, acquiring and releasing `'Session'` semaphores per config) or inside an active caller transaction (`@@trancount > 0`, acquiring `'Transaction'` semaphores held until the caller commits or rolls back).
- **Concurrency**: Acquires `z.Sync:<ConfigID>` semaphores (`@LockTimeout = -1`) in deterministic `ConfigID` order to wait for any in-flight Sync ticks to finish.
- **Permissions**: Requires `DROP` / `ALTER` on the temporary interface views in `@TargetDatabaseName`, `EXECUTE` on `z.usp_CopyDatabaseResolvePublication`, `z.usp_AcquireSemaphore`, and `z.usp_ReleaseSemaphore`, and `UPDATE` on `z.SyncConfig`, `z.SyncProgress`, and `z.SyncPublication`.

## Example

```sql
-- Preview and run cleanup on an unfinished CopyDatabase campaign
exec z.usp_CopyDatabaseCleanup
	@PublicationName = N'Copy_AppDB_To_AppDB_Copy',
	@ShowPlan = 1;

exec z.usp_CopyDatabaseCleanup
	@PublicationName = N'Copy_AppDB_To_AppDB_Copy';
```

## Dependencies

`z.SyncConfig`, `z.SyncProgress`, `z.SyncPublication`, `z.usp_AcquireSemaphore`, `z.usp_CopyDatabaseResolvePublication`, `z.usp_ReleaseSemaphore`.
