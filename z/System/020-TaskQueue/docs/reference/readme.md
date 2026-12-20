# Framework reference

[TaskQueue](../readme.md)

Choose an object below to inspect batch and task tables, audit logging, monitoring views, semaphore helpers, or lifecycle and execution procedures. Start with [usage and workflow patterns](../usage.md) for practical examples, and see [architecture and limitations](../architecture.md) for state diagrams, semaphore hierarchy, transaction ownership rules, and upgrade notes.

## Tables

| Object | Responsibility |
| --- | --- |
| [z.TaskQueueBatch](z.TaskQueueBatch.md) | Stores named task batches, worker concurrency limits, execution cycle tokens, and lifecycle timestamps |
| [z.TaskQueueTasks](z.TaskQueueTasks.md) | Stores per-task executor procedures, opaque parameters, `SortOrder` groups, retry policy, ownership, and computed `CompletionState` |
| [z.TaskQueueLog](z.TaskQueueLog.md) | Partitioned audit log of committed batch/task changes and launcher/worker diagnostic events |

## Views

| Object | Responsibility |
| --- | --- |
| [z.v_TaskQueuePendingTasks](z.v_TaskQueuePendingTasks.md) | Lists `Pending` and retryable `Failed` tasks in `Running` batches with attempts remaining |
| [z.v_TaskQueueRunningTasks](z.v_TaskQueueRunningTasks.md) | Lists `Running` task attempts across all batches (including `Stopped`) with live `IsTaskLockHeld` status |

## Triggers

| Object | Responsibility |
| --- | --- |
| [z.TRI_TaskQueueBatch](z.TRI_TaskQueueBatch.md) | Audits committed `INSERT`, `UPDATE`, and `DELETE` changes on `z.TaskQueueBatch` to `z.TaskQueueLog` |
| [z.TRI_TaskQueueTasks](z.TRI_TaskQueueTasks.md) | Audits committed `INSERT`, `UPDATE`, and `DELETE` changes on `z.TaskQueueTasks` to `z.TaskQueueLog` |

## Semaphore helper functions

| Object | Responsibility |
| --- | --- |
| [z.fn_TaskQueueGetBatchSemaphore](z.fn_TaskQueueGetBatchSemaphore.md) | Builds the logical worker-capacity semaphore name `z.TaskQueue.Worker:<BatchID>` |
| [z.fn_TaskQueueGetTaskSemaphore](z.fn_TaskQueueGetTaskSemaphore.md) | Builds the logical task semaphore name `z.TaskQueue.Task:<BatchID>:<TaskID>` |
| [z.fn_TaskQueueGetTaskSemaphoreSlot](z.fn_TaskQueueGetTaskSemaphoreSlot.md) | Builds the fixed slot-1 application-lock resource `1-z.TaskQueue.Task:<BatchID>:<TaskID>` |

## Batch definition and lifecycle procedures

| Object | Responsibility |
| --- | --- |
| [z.usp_TaskQueueCreateBatch](z.usp_TaskQueueCreateBatch.md) | Creates a new `Draft` batch with a caller-supplied or generated datetime-encoded `BatchID` |
| [z.usp_TaskQueueAddTask](z.usp_TaskQueueAddTask.md) | Adds a task to a `Draft` batch with automatic `TaskID`, `SortOrder`, and `TaskName` defaults |
| [z.usp_TaskQueueResolveBatch](z.usp_TaskQueueResolveBatch.md) | Resolves `@BatchID` and `@BatchName` from one lookup, preferring `@BatchID` when supplied |
| [z.usp_TaskQueueStartBatch](z.usp_TaskQueueStartBatch.md) | Publishes a `Draft` batch to `Ready` (or accepts an already `Ready` batch) and outputs `MaxConcurrentWorkers` and `ExecutionID` |
| [z.usp_TaskQueueStopBatch](z.usp_TaskQueueStopBatch.md) | Transitions a `Ready`, `Running`, or `Stopped` batch to `Stopped` so workers stop claiming new tasks |
| [z.usp_TaskQueueResumeBatch](z.usp_TaskQueueResumeBatch.md) | Transitions a `Stopped` batch back to `Ready` when no tasks are `Running` or terminally blocked |
| [z.usp_TaskQueueRestartBatch](z.usp_TaskQueueRestartBatch.md) | Resets a batch in any state (with no `Running` tasks) to `Ready` with a new `ExecutionID` and all tasks `Pending` |

## Execution, locking, and audit procedures

| Object | Responsibility |
| --- | --- |
| [z.usp_TaskQueueExecuteBatch](z.usp_TaskQueueExecuteBatch.md) | Admits a `Draft`/`Ready` batch, launches temporary unscheduled SQL Server Agent worker jobs, monitors them, and finalizes `Completed` |
| [z.usp_TaskQueueExecuteBatchWorker](z.usp_TaskQueueExecuteBatchWorker.md) | Worker loop that recovers unlocked `Running` tasks, claims due tasks in `SortOrder`, invokes executors, and records outcomes |
| [z.usp_TaskQueueLockBatchForChange](z.usp_TaskQueueLockBatchForChange.md) | Acquires the transaction-scoped `z.TaskQueue.Batch:<BatchID>` semaphore when inside an active transaction |
| [z.usp_TaskQueueSetAction](z.usp_TaskQueueSetAction.md) | Sets or clears `z.TaskQueue.Action` and `z.TaskQueue.ActionID` in `SESSION_CONTEXT` for audit correlation |
