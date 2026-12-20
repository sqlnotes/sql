# z.usp_TaskQueueExecuteBatchWorker

[TaskQueue](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_TaskQueueExecuteBatchWorker.sql)

## Purpose and behavior

Runs one task at a time in a single resolved `Running` batch until the batch is no longer `Running`, all `SortOrder` groups are satisfied, or the earliest unsatisfied `SortOrder` group can make no further progress.

Normally invoked by the temporary Agent jobs created by [z.usp_TaskQueueExecuteBatch](z.usp_TaskQueueExecuteBatch.md), or directly on dedicated connections when the caller manages the `Running` and `Completed` transitions. Calling a worker on a `Ready` (not `Running`) batch returns cleanly without processing tasks.

Per-iteration loop:

1. Opens a short transaction and acquires [z.usp_TaskQueueLockBatchForChange](z.usp_TaskQueueLockBatchForChange.md).
2. Reads `MaxConcurrentWorkers` and `ExecutionID` for the `Running` batch (exits cleanly if not `Running`; throws error `50000` if `MaxConcurrentWorkers < 1`).
3. **Crash recovery**: Marks any `Running` task in this batch with `IsTaskLockHeld = 0` in [z.v_TaskQueueRunningTasks](z.v_TaskQueueRunningTasks.md) as `Failed` (`LastErrorNumber = 50000`) under audit action `'Recover'`, keeping `AttemptsStarted`, clearing claim ownership, and scheduling retry via `RetryIntervalSecond` (minimum `1 s`).
4. Finds the lowest `SortOrder` with `CompletionState in (0, 1)`. Exits cleanly if none exist or if no task at that `SortOrder` can progress (`CompletionState = 0` and either `Status <> 'Pending'` or `AttemptsStarted <= MaxRetries`).
5. Selects the lowest `TaskID` from [z.v_TaskQueuePendingTasks](z.v_TaskQueuePendingTasks.md) at that `SortOrder` with `AvailableAtUTC <= sysutcdatetime()`. If none is due yet, commits, waits `300 ms`, and retries.
6. Acquires one session-owned slot on [z.fn_TaskQueueGetBatchSemaphore](z.fn_TaskQueueGetBatchSemaphore.md) (`@TotalCount = @MaxConcurrentWorkers`, `@LockTimeout = 0`). If `@BatchSlot = -1` (capacity full), commits, waits `1 s`, and retries; any other `<= 0` result exits cleanly.
7. Acquires slot `1` on [z.fn_TaskQueueGetTaskSemaphore](z.fn_TaskQueueGetTaskSemaphore.md) (`@TotalCount = 1`, `@LockOwner = 'Session'`, `@LockTimeout = 0`). Throws error `50000` if unavailable.
8. Claims the task (`Status = 'Running'`, `AttemptsStarted + 1`, fresh `ClaimToken`, `WorkerSessionID = @@spid`, `WorkerLoginTime`, `StartedAtUTC`) under audit action `'ExecuteTask'` and commits.
9. Invokes `exec @ExecutorProcedure @Parameters = @Parameters;` under `XACT_ABORT ON`. On SQL error, captures `error_number()` and `z.fn_GetFullErrorMessage()` and rolls back any open executor transaction. Return codes are ignored.
10. Re-acquires the batch change lock, updates the task outcome (`Succeeded` or `Failed`, `FinishedAtUTC`, `LastErrorNumber`, `LastErrorMessage`, retry `AvailableAtUTC`, clearing ownership) guarded by `Status = 'Running' and ClaimToken = @ClaimToken` under the same `'ExecuteTask'` `ActionID`, releases both session semaphores with `XACT_ABORT OFF` and `@SuppressException = 1`, and commits.

## Parameters and defaults

```text
@BatchID bigint = null
@BatchName nvarchar(128) = null
```

- `@BatchID` / `@BatchName`: Selects the batch via `z.usp_TaskQueueResolveBatch` (`@BatchID` takes precedence).

## Results and side effects

No result set of its own (executor result sets can reach a direct caller).

- Updates `z.TaskQueueTasks` for recovery, claim, and completion (never modifies `z.TaskQueueBatch.Status`).
- On unhandled worker error (`CATCH`), rolls back any open transaction, releases acquired semaphores (`@SuppressException = 1`), inserts a `'WorkerError'` entry into `z.TaskQueueLog` with `z.fn_GetFullErrorJson()`, clears audit context, and rethrows the original error even if the log insert fails.
- Throws error `50000` when called inside a transaction, with `IMPLICIT_TRANSACTIONS ON`, when `MaxConcurrentWorkers < 1`, when the task lock cannot be acquired, when the claim update matches `0` rows, or when completion ownership (`ClaimToken`) no longer matches.

## Transactions, permissions, and limits

- **Connection requirements**: Sets `nocount, xact_abort on`. Requires a dedicated connection with `@@trancount = 0`, `IMPLICIT_TRANSACTIONS OFF`, and no MARS or interleaved commands.
- **Required `SET` options**: Writing to `z.TaskQueueTasks` requires `ANSI_NULLS`, `ANSI_PADDING`, `ANSI_WARNINGS`, `ARITHABORT`, `CONCAT_NULL_YIELDS_NULL`, and `QUOTED_IDENTIFIER` `ON`, with `NUMERIC_ROUNDABORT OFF`.
- **Disconnected vs. interrupted sessions**: An interrupted but still-connected session retains its session application locks; disconnect it before recovery or reuse.
- **Permissions**: Requires `EXECUTE` on TaskQueue procedures, Semaphore procedures, and every referenced `@ExecutorProcedure`, `SELECT` on `z.TaskQueueBatch`, `z.v_TaskQueuePendingTasks`, `z.v_TaskQueueRunningTasks`, and `sys.dm_exec_sessions`, `SELECT`/`UPDATE` on `z.TaskQueueTasks`, and `INSERT` on `z.TaskQueueLog`.

## Example

```sql
exec z.usp_TaskQueueExecuteBatchWorker @BatchID = @BatchID;
```

## Dependencies

`z.TaskQueueBatch`, `z.TaskQueueTasks`, `z.TaskQueueLog`, `z.v_TaskQueuePendingTasks`, `z.v_TaskQueueRunningTasks`, `z.fn_TaskQueueGetBatchSemaphore`, `z.fn_TaskQueueGetTaskSemaphore`, `z.usp_TaskQueueResolveBatch`, `z.usp_TaskQueueLockBatchForChange`, `z.usp_TaskQueueSetAction`, `z.usp_AcquireSemaphore`, `z.usp_ReleaseSemaphore`, `z.fn_GetFullErrorMessage`, `z.fn_GetFullErrorJson`, `sys.dm_exec_sessions`.
