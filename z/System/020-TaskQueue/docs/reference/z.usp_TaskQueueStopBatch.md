# z.usp_TaskQueueStopBatch

[TaskQueue](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_TaskQueueStopBatch.sql)

## Purpose and behavior

Transitions a `Ready`, `Running`, or `Stopped` batch to `Stopped` and clears `FinishedAtUTC`.

In-flight task attempts already claimed by workers finish normally and record their results, while workers stop claiming new tasks once they see `Status <> 'Running'`. Calling `StopBatch` on an already `Stopped` batch succeeds as a no-op (no `UPDATE` or audit row is written).

## Parameters and defaults

```text
@BatchID bigint = null
@BatchName nvarchar(128) = null
```

- `@BatchID` / `@BatchName`: Selects the batch via `z.usp_TaskQueueResolveBatch` (`@BatchID` takes precedence).

## Results and side effects

No result set.

- Updates `z.TaskQueueBatch` (`Status = 'Stopped'`, `FinishedAtUTC = null`) under audit action `'Stop'` when `Status <> 'Stopped'`, then clears the audit action context.
- Prevents an active [z.usp_TaskQueueExecuteBatch](z.usp_TaskQueueExecuteBatch.md) launcher from later overwriting `Stopped` with `Completed` (its guarded `UPDATE` becomes a no-op).
- Throws error `50000` if the batch does not exist or is in `'Draft'` or `'Completed'` status.

## Transactions, permissions, and limits

- **Transaction ownership**: Opens a short transaction (`BEGIN TRAN` / `COMMIT`) and acquires [z.usp_TaskQueueLockBatchForChange](z.usp_TaskQueueLockBatchForChange.md). A successful nested call leaves the caller's outer transaction open; **any error executes `ROLLBACK`, rolling back the entire active transaction including caller work**. Does not alter transaction session settings.
- **Permissions**: Requires `EXECUTE` on `z.usp_TaskQueueStopBatch` and `SELECT`/`UPDATE` on `z.TaskQueueBatch` (plus `INSERT` on `z.TaskQueueLog` via `z.TRI_TaskQueueBatch`).

## Example

```sql
exec z.usp_TaskQueueStopBatch @BatchID = @BatchID;
```

## Dependencies

`z.TaskQueueBatch`, `z.usp_TaskQueueResolveBatch`, `z.usp_TaskQueueLockBatchForChange`, `z.usp_TaskQueueSetAction`.
