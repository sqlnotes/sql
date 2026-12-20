# z.usp_CopyDatabaseSync

[CopyMoveSwap](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_CopyDatabaseSync.sql)

## Purpose and behavior

Validates a `CopyDatabase` `z.SyncPublication` via [z.usp_CopyDatabaseResolvePublication](z.usp_CopyDatabaseResolvePublication.md) and synchronizes all active `'Prepared'` tables in the campaign outside any caller transaction by delegating to [`z.usp_SyncPublication`](../../../020-Sync/docs/reference/z.usp_SyncPublication.md).

## Parameters and defaults

```text
@PublicationID int = null
@PublicationName nvarchar(128) = null
@RaiseError bit = 0
```

- `@PublicationID`: Target `CopyDatabase` publication ID.
- `@PublicationName`: Target `CopyDatabase` publication name.
- `@RaiseError`: Passed to `z.usp_SyncPublication` (`0` default records errors in `z.SyncProgress` and continues; `1` raises summary error `50000` after the pass if any config failed).

## Results and side effects

- Returns no result set.
- If no active `'Prepared'` configs remain in the publication, prints `'No active prepared database-copy configs found to synchronize.'` and returns without error.
- Copies initial rows or incremental Change Tracking deltas from source to target and updates `z.SyncProgress` / `z.SyncHistory`.
- Throws error `50000` when called inside a transaction or with `IMPLICIT_TRANSACTIONS ON`, when the publication is not a valid `CopyDatabase` publication, when active configs are not in `'Prepared'` state, or when `@RaiseError = 1` and a config fails.

## Transactions, permissions, and limits

- **Transaction ownership**: Sets `NOCOUNT, XACT_ABORT ON`. Rejects active caller transactions (`@@trancount > 0`) and `IMPLICIT_TRANSACTIONS ON` (`@@options & 2 = 2`).
- **Concurrency and SQL Server Agent**: Controlled by `z.SyncPublication.MaxInitializationTasks` and `MaxIncrementalTasks` (default `3` each, requiring SQL Server Agent when total effective workers across both groups exceed `1`, or running inline when `1`).
- **Permissions**: Requires `EXECUTE` on `z.usp_CopyDatabaseResolvePublication` and `z.usp_SyncPublication`, `SELECT` on `z.SyncConfig`, `z.SyncProgress`, and `z.v_SyncProgress`, plus source/target data permissions required by `020-Sync`.

## Example

```sql
exec z.usp_CopyDatabaseSync
	@PublicationName = N'Copy_AppDB_To_AppDB_Copy',
	@RaiseError = 1;
```

## Dependencies

`z.SyncConfig`, `z.SyncProgress`, `z.usp_CopyDatabaseResolvePublication`, `z.usp_SyncPublication`, `z.v_SyncProgress`.
