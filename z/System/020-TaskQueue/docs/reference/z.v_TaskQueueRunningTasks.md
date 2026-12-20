# z.v_TaskQueueRunningTasks

[TaskQueue](../readme.md) | [Reference](readme.md) | [Source](../../modules/1020%20Views/z.v_TaskQueueRunningTasks.sql)

## Purpose and behavior

Lists all task rows with `Status = 'Running'` across every batch—including `Stopped` batches—along with worker claim metadata and a live `IsTaskLockHeld` indicator.

`IsTaskLockHeld` evaluates `applock_mode('public', <slot>, 'Session') <> 'NoLock'` or `applock_test('public', <slot>, 'Exclusive', 'Session') <> 1` on [z.fn_TaskQueueGetTaskSemaphoreSlot](z.fn_TaskQueueGetTaskSemaphoreSlot.md). It reports `1` if the current session holds the task execution lock or another session would block an exclusive session acquisition at that instant, and `0` when the lock is unheld (an orphaned `Running` row eligible for recovery).

## Columns

| Column | Source | Meaning |
| --- | --- | --- |
| BatchID | `z.TaskQueueTasks.BatchID` | Owning batch identifier |
| ExecutionID | `z.TaskQueueBatch.ExecutionID` | Current execution cycle identifier |
| BatchName | `z.TaskQueueBatch.BatchName` | Unique batch name |
| BatchType | `z.TaskQueueBatch.BatchType` | Batch classification |
| BatchStatus | `z.TaskQueueBatch.Status` | Current batch status (may be `'Running'`, `'Stopped'`, etc.) |
| MaxConcurrentWorkers | `z.TaskQueueBatch.MaxConcurrentWorkers` | Current batch concurrency limit |
| TaskID | `z.TaskQueueTasks.TaskID` | Per-batch task identifier |
| TaskName | `z.TaskQueueTasks.TaskName` | Task display name |
| Description | `z.TaskQueueTasks.Description` | Optional task description |
| ExecutorProcedure | `z.TaskQueueTasks.ExecutorProcedure` | Stored procedure being invoked |
| Parameters | `z.TaskQueueTasks.Parameters` | Opaque executor payload |
| SortOrder | `z.TaskQueueTasks.SortOrder` | Execution stage |
| CompletionCondition | `z.TaskQueueTasks.CompletionCondition` | `'Succeeded'`, `'Failed'`, or `'Finished'` |
| Status | `z.TaskQueueTasks.Status` | Always `'Running'` |
| MaxRetries | `z.TaskQueueTasks.MaxRetries` | Maximum retries after the initial attempt |
| RetryIntervalSecond | `z.TaskQueueTasks.RetryIntervalSecond` | Configured retry delay in seconds |
| AttemptsStarted | `z.TaskQueueTasks.AttemptsStarted` | Attempt number currently running |
| ClaimToken | `z.TaskQueueTasks.ClaimToken` | Unique token for this running attempt |
| WorkerSessionID | `z.TaskQueueTasks.WorkerSessionID` | `@@spid` recorded when claimed |
| WorkerLoginTime | `z.TaskQueueTasks.WorkerLoginTime` | Session `login_time` recorded when claimed |
| CreatedAtUTC | `z.TaskQueueTasks.CreatedAtUTC` | Task creation timestamp |
| StartedAtUTC | `z.TaskQueueTasks.StartedAtUTC` | UTC timestamp when this attempt was claimed |
| IsTaskLockHeld | Computed `bit` | `1` if the task's session application lock is held at query time; `0` if unlocked (orphaned) |

## Transactions, permissions, and limits

- **Lock owner visibility**: `IsTaskLockHeld` detects whether the lock is held, not which session owns it.
- **Lifecycle blocking**: [z.usp_TaskQueueResumeBatch](z.usp_TaskQueueResumeBatch.md) and [z.usp_TaskQueueRestartBatch](z.usp_TaskQueueRestartBatch.md) reject any batch with rows in `z.v_TaskQueueRunningTasks`, including unlocked (`IsTaskLockHeld = 0`) rows awaiting recovery.
- **Recovery scope**: [z.usp_TaskQueueExecuteBatchWorker](z.usp_TaskQueueExecuteBatchWorker.md) recovers `IsTaskLockHeld = 0` rows only for `Running` batches; orphaned `Running` tasks in a `Stopped` batch require reconciliation before resuming or restarting.
- **Permissions**: Requires `SELECT` on `z.v_TaskQueueRunningTasks` and `EXECUTE` on `z.fn_TaskQueueGetTaskSemaphoreSlot`.

## Example

```sql
select BatchID, BatchName, BatchStatus, TaskID, TaskName, WorkerSessionID, StartedAtUTC, IsTaskLockHeld
from z.v_TaskQueueRunningTasks
where BatchID = @BatchID;
```

## Dependencies

`z.TaskQueueTasks`, `z.TaskQueueBatch`, `z.fn_TaskQueueGetTaskSemaphoreSlot`. Referenced by `z.usp_TaskQueueResumeBatch`, `z.usp_TaskQueueRestartBatch`, and `z.usp_TaskQueueExecuteBatchWorker`.
