# z.usp_TaskQueueRestartBatch

[TaskQueue](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_TaskQueueRestartBatch.sql)

## Purpose and behavior

Resets a batch in **any** status—provided no task is currently `Running`—back to `Ready` with a brand-new `ExecutionID`, and resets every task in the batch to `Pending` with `AttemptsStarted = 0` and immediate `AvailableAtUTC`.

The batch update runs before the task reset under a single shared `ActionID` and `'Restart'` action so every reset task's audit entry in [z.TaskQueueLog](z.TaskQueueLog.md) is stamped with the new `ExecutionID`, while the batch audit entry preserves the previous `ExecutionID` in `BeforeJson`. Earlier side effects committed by executor procedures in application tables persist—ensure executors are idempotent or reconciled before restarting.

## Parameters and defaults

```text
@BatchID bigint = null
@BatchName nvarchar(128) = null
```

- `@BatchID` / `@BatchName`: Selects the batch via `z.usp_TaskQueueResolveBatch` (`@BatchID` takes precedence).

## Results and side effects

No result set.

- Updates `z.TaskQueueBatch`: `Status = 'Ready'`, `ExecutionID = newid()`, `LastErrorMessage = null`, `StartedAtUTC = null`, `FinishedAtUTC = null`.
- Updates all rows in `z.TaskQueueTasks` for `@BatchID`: `Status = 'Pending'`, `AttemptsStarted = 0`, `AvailableAtUTC = sysutcdatetime()`, `ClaimToken = null`, `WorkerSessionID = null`, `WorkerLoginTime = null`, `StartedAtUTC = null`, `FinishedAtUTC = null`, `LastErrorNumber = null`, `LastErrorMessage = null`.
- Clears the audit action context on success or error.
- Throws error `50000` if the batch does not exist or has any row in [z.v_TaskQueueRunningTasks](z.v_TaskQueueRunningTasks.md) (including unlocked `Running` rows).

## Transactions, permissions, and limits

- **Transaction ownership**: Opens a short transaction (`BEGIN TRAN` / `COMMIT`) and acquires [z.usp_TaskQueueLockBatchForChange](z.usp_TaskQueueLockBatchForChange.md). A successful nested call leaves the caller's outer transaction open; **any error rolls back the entire active transaction including caller work**. Does not alter transaction session settings.
- **Required `SET` options**: Because `RestartBatch` updates `z.TaskQueueTasks`, the session must have `ANSI_NULLS`, `ANSI_PADDING`, `ANSI_WARNINGS`, `ARITHABORT`, `CONCAT_NULL_YIELDS_NULL`, and `QUOTED_IDENTIFIER` `ON`, with `NUMERIC_ROUNDABORT OFF`.
- **Permissions**: Requires `EXECUTE` on `z.usp_TaskQueueRestartBatch`, `SELECT`/`UPDATE` on `z.TaskQueueBatch` and `z.TaskQueueTasks`, and `SELECT` on `z.v_TaskQueueRunningTasks` (plus `INSERT` on `z.TaskQueueLog` via triggers).

## Example

```sql
exec z.usp_TaskQueueRestartBatch @BatchID = @BatchID;
exec z.usp_TaskQueueExecuteBatch @BatchID = @BatchID;
```

## Dependencies

`z.TaskQueueBatch`, `z.TaskQueueTasks`, `z.v_TaskQueueRunningTasks`, `z.usp_TaskQueueResolveBatch`, `z.usp_TaskQueueLockBatchForChange`, `z.usp_TaskQueueSetAction`.
