# z.TRI_v_SyncProgress

[Sync](../readme.md) | [Reference](readme.md) | [Source](../../modules/1050%20Triggers/z.TRI_v_SyncProgress.sql)

## Target and behavior

`INSTEAD OF UPDATE, DELETE` trigger on [z.v_SyncProgress](z.v_SyncProgress.md) that lets operators enable/disable configs or reset progress directly through the monitoring view:

- **`UPDATE` statements**: when `update(IsActive)` is true, updates `z.SyncConfig.IsActive` for the matching `ConfigID` rows. Changes to any other columns in `UPDATE` are silently ignored.
- **`DELETE` statements**: deletes matching `ConfigID` rows from [z.SyncProgress](z.SyncProgress.md), resetting saved watermarks and `IsInitializationCompleted` without removing the [z.SyncConfig](z.SyncConfig.md) definition.

## Practical use

```sql
-- Pause a single config
update z.v_SyncProgress
set IsActive = 0
where Name = N'Pub1-dbo-Orders';

-- Reset progress to force a fresh initial load on the next run
delete from z.v_SyncProgress
where Name = N'Pub1-dbo-Orders';
```

## Input and results

Operates on `inserted` and `deleted`; produces no result sets (`set nocount, xact_abort on`). Exits immediately when both `inserted` and `deleted` are empty.

## Dependencies, transactions and limits

- Depends on [z.v_SyncProgress](z.v_SyncProgress.md), [z.SyncConfig](z.SyncConfig.md), and [z.SyncProgress](z.SyncProgress.md).
- Runs inside the caller's transaction with `xact_abort on`.
- `INSERT` into `z.v_SyncProgress` is not supported by this trigger.
- Setting `IsActive = 1` via `UPDATE z.v_SyncProgress` updates only `z.SyncConfig.IsActive`; if the owning publication or source/target connection is inactive, the view's derived `IsActive` remains `0`.
- Deleting a `NotStarted` row (which has no `z.SyncProgress` row) is a successful no-op.
