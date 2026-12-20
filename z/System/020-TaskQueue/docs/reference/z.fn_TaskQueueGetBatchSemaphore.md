# z.fn_TaskQueueGetBatchSemaphore

[TaskQueue](../readme.md) | [Reference](readme.md) | [Source](../../modules/1010%20Functions/z.fn_TaskQueueGetBatchSemaphore.sql)

## Purpose and behavior

Scalar function that builds the logical worker-capacity semaphore name for one batch:

```text
z.TaskQueue.Worker:<BatchID>
```

[z.usp_TaskQueueExecuteBatchWorker](z.usp_TaskQueueExecuteBatchWorker.md) passes this name to `z.usp_AcquireSemaphore` and `z.usp_ReleaseSemaphore` (`@LockOwner = 'Session'`) with `@TotalCount = MaxConcurrentWorkers` to bound parallel task execution within a batch.

## Parameters and defaults

```text
@BatchID bigint
```

- `@BatchID`: Target batch identifier.

## Results and side effects

Returns `nvarchar(200)` (`N'z.TaskQueue.Worker:' + convert(nvarchar(20), @BatchID)`), or `NULL` if `@BatchID` is `NULL`. Pure deterministic string formatting with no side effects.

## Transactions, permissions, and limits

- Requires `EXECUTE` on `z.fn_TaskQueueGetBatchSemaphore`.
- Changing `z.TaskQueueBatch.MaxConcurrentWorkers` affects subsequent semaphore acquisitions by workers; increasing it can admit waiting workers, while the number of Agent jobs is fixed at launch.

## Example

```sql
select z.fn_TaskQueueGetBatchSemaphore(1001);
-- Returns: N'z.TaskQueue.Worker:1001'
```

## Dependencies

None. Referenced by `z.usp_TaskQueueExecuteBatchWorker`.
