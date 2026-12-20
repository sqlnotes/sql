# z.usp_MoveTableSync

[CopyMoveSwap](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_MoveTableSync.sql)

## Purpose and behavior

Synchronizes active `'Prepared'` swap configs matching the selector outside any caller transaction:

- **Whole-publication calls** (`@PublicationID` or `@PublicationName` with `@TableName` and `@ConfigID` both `null`) delegate to [`z.usp_SyncPublication`](../../../020-Sync/docs/reference/z.usp_SyncPublication.md), running active configs according to `z.SyncPublication.MaxInitializationTasks` and `MaxIncrementalTasks` (default `3` each).
- **Single-table or single-config calls** (`@TableName` or `@ConfigID` supplied) invoke [`z.usp_SyncOne`](../../../020-Sync/docs/reference/z.usp_SyncOne.md) directly.

## Parameters and defaults

```text
@PublicationID int = null
@PublicationName nvarchar(128) = null
@TableName nvarchar(max) = null
@ConfigID int = null
@RaiseError bit = 0
```

- `@PublicationID`: Target publication ID (primary campaign selector).
- `@PublicationName`: Target publication name.
- `@TableName`: Optional source table filter (one- or two-part name) or standalone selector when unique across active prepared swaps.
- `@ConfigID`: Direct `z.SyncConfig.ConfigID` selector.
- `@RaiseError`: When `0` (default), errors are recorded in `z.SyncProgress` and remaining tables continue. When `1`, publication-wide runs finish the pass and raise summary error `50000` via `z.usp_SyncPublication`; single-table/single-config runs rethrow immediately via `z.usp_SyncOne`.

## Results and side effects

- Returns no result set.
- Copies initial rows or incremental Change Tracking deltas into replacement shadow tables via `020-Sync` and updates `z.SyncProgress` / `z.SyncHistory`.
- If the publication or config exists but has no remaining active `'Prepared'` configs, returns cleanly without error.
- Overlapping publication runs are skipped cleanly via `z.SyncPublication:<PublicationID>`, and busy configs held by another Sync session are skipped cleanly via `z.usp_SyncOne`'s non-blocking `@LockTimeout = 0` semaphore.
- Throws error `50000` when invoked inside a transaction or with `IMPLICIT_TRANSACTIONS ON`, when no selector is provided, when selectors conflict or match non-swap / non-`ChangeTracking` configs, or when `@RaiseError = 1` and a config fails.

## Transactions, permissions, and limits

- **Transaction ownership**: Sets `NOCOUNT, XACT_ABORT ON`. Rejects active caller transactions (`@@trancount > 0`) and `IMPLICIT_TRANSACTIONS ON` (`@@options & 2 = 2`), matching `z.usp_SyncPublication`.
- **SQL Server Agent requirement**: Whole-publication runs execute through `z.usp_SyncPublication` and run inline without SQL Server Agent only when total effective workers across the initialization and incremental groups equal `1` (a mixed publication with both initialization and incremental configs still requires SQL Server Agent even when both limits are `1`). For Agent-free runs on individual tables, target `@TableName` or `@ConfigID`.
- **Change Tracking retention**: Keeping Change Tracking retention from expiring (and avoiding disabling Change Tracking or truncating source tables during an active swap) is the caller's responsibility; `020-Sync`'s `ChangeTracking` filter clamps an expired watermark upward. Configure adequate retention and set `@InitDeltaIntervalInSecond > 0` in `z.usp_MoveTablePrepare` for long initial loads.
- **Permissions**: Requires `EXECUTE` on `z.usp_SyncPublication` and `z.usp_SyncOne`, `SELECT` on `020-Sync` metadata tables, and source/target data access permissions required by `020-Sync`.

## Example

```sql
-- Initial load and incremental catch-up ticks (@@trancount = 0)
exec z.usp_MoveTableSync @PublicationName = N'RebuildOrders', @RaiseError = 1;
exec z.usp_MoveTableSync @PublicationName = N'RebuildOrders', @RaiseError = 1;
```

## Dependencies

`z.SyncConfig`, `z.SyncConnection`, `z.SyncFilter`, `z.SyncProgress`, `z.SyncPublication`, `z.usp_SyncOne`, `z.usp_SyncPublication`.
