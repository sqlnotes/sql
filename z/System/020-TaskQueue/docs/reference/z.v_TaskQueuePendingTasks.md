# z.v_TaskQueuePendingTasks

[TaskQueue](../readme.md) | [Reference](readme.md) | [Source](../../modules/1020%20Views/z.v_TaskQueuePendingTasks.sql)

## Purpose and behavior

Lists `Pending` and retryable `Failed` tasks belonging to `Running` batches whose `CompletionState = 0` and `AttemptsStarted <= MaxRetries`.

The view is designed both for operational monitoring of outstanding work and as the candidate source queried by [z.usp_TaskQueueExecuteBatchWorker](z.usp_TaskQueueExecuteBatchWorker.md) under the batch change lock. Because the view does not filter by `AvailableAtUTC`, `SortOrder`, or live worker capacity, it includes delayed retries, tasks waiting in later `SortOrder` groups, and tasks waiting on worker capacity slots.

## Columns

| Column | Source | Meaning |
| --- | --- | --- |
| BatchID | `z.TaskQueueTasks.BatchID` | Owning batch identifier |
| ExecutionID | `z.TaskQueueBatch.ExecutionID` | Current execution cycle identifier |
| BatchName | `z.TaskQueueBatch.BatchName` | Unique batch name |
| BatchType | `z.TaskQueueBatch.BatchType` | Batch classification |
| BatchStatus | `z.TaskQueueBatch.Status` | Always `'Running'` for rows returned by this view |
| MaxConcurrentWorkers | `z.TaskQueueBatch.MaxConcurrentWorkers` | Current batch concurrency limit |
| TaskID | `z.TaskQueueTasks.TaskID` | Per-batch task identifier |
| TaskName | `z.TaskQueueTasks.TaskName` | Task display name |
| Description | `z.TaskQueueTasks.Description` | Optional task description |
| ExecutorProcedure | `z.TaskQueueTasks.ExecutorProcedure` | Stored procedure to invoke |
| Parameters | `z.TaskQueueTasks.Parameters` | Opaque payload passed to the executor |
| SortOrder | `z.TaskQueueTasks.SortOrder` | Execution stage |
| CompletionCondition | `z.TaskQueueTasks.CompletionCondition` | `'Succeeded'`, `'Failed'`, or `'Finished'` |
| Status | `z.TaskQueueTasks.Status` | `'Pending'` or `'Failed'` |
| MaxRetries | `z.TaskQueueTasks.MaxRetries` | Maximum retries after the initial attempt |
| RetryIntervalSecond | `z.TaskQueueTasks.RetryIntervalSecond` | Configured retry delay in seconds |
| AttemptsStarted | `z.TaskQueueTasks.AttemptsStarted` | Attempts claimed so far (`<= MaxRetries`) |
| AvailableAtUTC | `z.TaskQueueTasks.AvailableAtUTC` | Earliest UTC time the task is eligible to be claimed |
| CreatedAtUTC | `z.TaskQueueTasks.CreatedAtUTC` | UTC creation timestamp |
| LastErrorNumber | `z.TaskQueueTasks.LastErrorNumber` | Latest SQL error number (`NULL` if never failed) |
| LastErrorMessage | `z.TaskQueueTasks.LastErrorMessage` | Latest error message (`NULL` if never failed) |

## Transactions, permissions, and limits

- **Read-only monitoring**: Querying the view takes standard read locks and does not claim tasks. Only [z.usp_TaskQueueExecuteBatchWorker](z.usp_TaskQueueExecuteBatchWorker.md) claims tasks under [z.usp_TaskQueueLockBatchForChange](z.usp_TaskQueueLockBatchForChange.md).
- **Permissions**: Requires `SELECT` on `z.v_TaskQueuePendingTasks` (or underlying `z.TaskQueueTasks` and `z.TaskQueueBatch`).

## Example

```sql
select BatchID, BatchName, SortOrder, TaskID, TaskName, Status, AttemptsStarted, MaxRetries, AvailableAtUTC
from z.v_TaskQueuePendingTasks
where BatchID = @BatchID
order by SortOrder, TaskID;
```

## Dependencies

`z.TaskQueueTasks`, `z.TaskQueueBatch`. Referenced by `z.usp_TaskQueueExecuteBatchWorker`.
