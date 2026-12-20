# z.usp_TaskQueueStartBatch

[TaskQueue](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_TaskQueueStartBatch.sql)

## Purpose and behavior

Publishes a `Draft` batch as `Ready`—or accepts an already `Ready` batch—without scanning tasks, and returns the batch's `MaxConcurrentWorkers` and existing `ExecutionID` through optional `OUTPUT` parameters.

Use this procedure when preparing a batch for [z.usp_TaskQueueExecuteBatch](z.usp_TaskQueueExecuteBatch.md) or when managing direct worker execution (see [Pattern 5 in usage.md](../usage.md#pattern-5-direct-worker-invocation-without-agent-jobs)).

## Parameters and defaults

```text
@BatchID bigint = null
@BatchName nvarchar(128) = null
@MaxConcurrentWorkers int = null output
@RequireWorkerLimit bit = 0
@ExecutionID uniqueidentifier = null output
```

- `@BatchID` / `@BatchName`: Selects the batch via `z.usp_TaskQueueResolveBatch` (`@BatchID` takes precedence).
- `@MaxConcurrentWorkers`: Optional output parameter receiving the batch's stored `MaxConcurrentWorkers`.
- `@RequireWorkerLimit`: When `1`, requires `MaxConcurrentWorkers > 0`. When `0` or `NULL` (default), allows `MaxConcurrentWorkers = 0` to transition to `Ready` (though both execution procedures still require `MaxConcurrentWorkers > 0` before running tasks).
- `@ExecutionID`: Optional output parameter receiving the batch's existing `ExecutionID`.

## Results and side effects

No result set.

- Performs a single `UPDATE` on `z.TaskQueueBatch` setting `Status = 'Ready'` under audit action `'Start'` and clears the audit action context on success or error.
- Throws error `50000` if the batch does not exist, is not in `'Draft'` or `'Ready'` status, or fails the `@RequireWorkerLimit = 1` check.

## Transactions, permissions, and limits

- **Caller transaction participation**: Sets `nocount on` only; does not begin, commit, or roll back transactions or alter transaction session settings. Calls [z.usp_TaskQueueLockBatchForChange](z.usp_TaskQueueLockBatchForChange.md), which locks the batch when `@@trancount > 0`.
- **Does not start workers**: Transitioning to `Ready` does not set `Running` or launch workers. Calling [z.usp_TaskQueueExecuteBatchWorker](z.usp_TaskQueueExecuteBatchWorker.md) on a `Ready` batch returns immediately without claiming tasks.
- **Permissions**: Requires `EXECUTE` on `z.usp_TaskQueueStartBatch` and `SELECT`/`UPDATE` on `z.TaskQueueBatch` (plus `INSERT` on `z.TaskQueueLog` via `z.TRI_TaskQueueBatch`).

## Example

```sql
declare @MaxWorkers int, @ExecutionID uniqueidentifier;
exec z.usp_TaskQueueStartBatch
	@BatchID = @BatchID,
	@RequireWorkerLimit = 1,
	@MaxConcurrentWorkers = @MaxWorkers output,
	@ExecutionID = @ExecutionID output;
```

## Dependencies

`z.TaskQueueBatch`, `z.usp_TaskQueueResolveBatch`, `z.usp_TaskQueueLockBatchForChange`, `z.usp_TaskQueueSetAction`.
