# z.usp_TaskQueueResumeBatch

[TaskQueue](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_TaskQueueResumeBatch.sql)

## Purpose and behavior

Transitions a `Stopped` batch back to `Ready` while preserving its `ExecutionID`, completed task progress, attempt counts, and retry availability timestamps.

Before transitioning, the procedure verifies under the batch change lock that:

1. The batch is currently `Stopped`.
2. No task row exists in [z.v_TaskQueueRunningTasks](z.v_TaskQueueRunningTasks.md) for the batch (including any unlocked `Running` row awaiting recovery).
3. No task row in `z.TaskQueueTasks` has `CompletionState = 1` (terminal unmet condition) or `Status = 'Pending' and AttemptsStarted > MaxRetries`.

After `ResumeBatch` succeeds, launch the batch again with [z.usp_TaskQueueExecuteBatch](z.usp_TaskQueueExecuteBatch.md) (or direct worker execution) to continue processing remaining tasks.

## Parameters and defaults

```text
@BatchID bigint = null
@BatchName nvarchar(128) = null
```

- `@BatchID` / `@BatchName`: Selects the batch via `z.usp_TaskQueueResolveBatch` (`@BatchID` takes precedence).

## Results and side effects

No result set.

- Updates `z.TaskQueueBatch` (`Status = 'Ready'`, `FinishedAtUTC = null`) under audit action `'Resume'` and clears the audit action context.
- Throws error `50000` if:
  - The batch does not exist or is not `Stopped`.
  - Any task in the batch is still `Running` (`'The batch has Running tasks; wait for completion or recover ownership before changing it.'`).
  - Any task has `CompletionState = 1` or `Pending` with `AttemptsStarted > MaxRetries` (`'Unresolved task outcomes prevent resume; reconcile them or explicitly restart the batch.'`).

## Transactions, permissions, and limits

- **Transaction ownership**: Opens a short transaction (`BEGIN TRAN` / `COMMIT`) and acquires [z.usp_TaskQueueLockBatchForChange](z.usp_TaskQueueLockBatchForChange.md). A successful nested call leaves the caller's outer transaction open; **any error rolls back the entire active transaction including caller work**. Does not alter transaction session settings.
- **Orphaned `Running` tasks in a `Stopped` batch**: Workers only auto-recover `Running` batches. If a worker died while the batch was `Stopped`, reconcile the orphaned `Running` row before calling `ResumeBatch`.
- **Permissions**: Requires `EXECUTE` on `z.usp_TaskQueueResumeBatch`, `SELECT`/`UPDATE` on `z.TaskQueueBatch`, and `SELECT` on `z.v_TaskQueueRunningTasks` and `z.TaskQueueTasks` (plus `INSERT` on `z.TaskQueueLog` via `z.TRI_TaskQueueBatch`).

## Example

```sql
exec z.usp_TaskQueueResumeBatch @BatchID = @BatchID;
exec z.usp_TaskQueueExecuteBatch @BatchID = @BatchID;
```

## Dependencies

`z.TaskQueueBatch`, `z.TaskQueueTasks`, `z.v_TaskQueueRunningTasks`, `z.usp_TaskQueueResolveBatch`, `z.usp_TaskQueueLockBatchForChange`, `z.usp_TaskQueueSetAction`.
