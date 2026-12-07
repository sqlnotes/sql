# z.TRI_SyncProgress

[Sync](../readme.md) | [Reference](readme.md) | [Source](../../modules/1050%20Triggers/z.TRI_SyncProgress.sql)

## Target and behavior

`AFTER INSERT, UPDATE` trigger on [z.SyncProgress](z.SyncProgress.md) that archives successful non-empty runs into [z.SyncHistory](z.SyncHistory.md) and writes the newly generated `SyncHistoryID` back to `z.SyncProgress`. Applications update progress via [z.usp_UpdateSyncProgress](z.usp_UpdateSyncProgress.md) rather than invoking this trigger directly.

A row in `inserted` is archived only when all of the following conditions hold:

- `EndDate` is not NULL (the run has finished).
- `CurrentError` is NULL (the run succeeded).
- `TotalRows > 0` (at least one row was transferred).
- `SyncHistoryID` is NULL (not already archived).
- Either the row is newly inserted (`deleted.ConfigID is null`) or it transitioned from running to finished (`deleted.EndDate is null`).

When one or more rows are inserted into `z.SyncHistory`, the trigger updates `z.SyncProgress.SyncHistoryID` for those configs with the generated `SyncHistoryID` values. `BatchCount` defaults to `0` (`isnull(i.BatchCount, 0)`) in the inserted history row.

## Input and results

Operates on the `inserted` and `deleted` trigger tables; produces no result sets (`set nocount, xact_abort on`). Exits immediately when `trigger_nestlevel(object_id('z.TRI_SyncProgress')) > 1` (preventing recursion from its own `SyncHistoryID` write-back) or when `inserted` is empty.

## Dependencies, transactions and limits

- Depends on [z.SyncProgress](z.SyncProgress.md) and [z.SyncHistory](z.SyncHistory.md) (including `z.SyncHistory`'s default `SyncHistoryID` expression and partition scheme).
- Runs inside the caller's `INSERT`/`UPDATE` transaction with `xact_abort on`. Any failure inserting into `z.SyncHistory` rolls back the progress update.
- Zero-row runs (`TotalRows = 0` or `NULL`), failed runs (`CurrentError is not null`), and subsequent updates to an already-completed row (`deleted.EndDate is not null`) do not create `z.SyncHistory` entries.
