# z.usp_TaskQueueLockBatchForChange

[TaskQueue](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_TaskQueueLockBatchForChange.sql)

## Purpose and behavior

Acquires a single transaction-owned System semaphore slot on `z.TaskQueue.Batch:<BatchID>` with unlimited wait to serialize lifecycle transitions, worker task claims, crash recovery, and outcome recording for one batch.

When called outside an active transaction (`@@trancount = 0`), returns immediately without acquiring any lock. When called inside an active transaction (`@@trancount > 0`), the acquired lock remains held until the transaction commits or rolls back.

## Parameters and defaults

```text
@BatchID bigint
```

- `@BatchID`: Target batch identifier to lock.

## Results and side effects

No result set.

- Calls `z.usp_AcquireSemaphore` with `@SemaphoreName = N'z.TaskQueue.Batch:' + convert(nvarchar(20), @BatchID)`, `@TotalCount = 1`, and `@LockOwner = 'Transaction'`.
- Throws error `50000` (`'Cannot acquire the TaskQueue batch change semaphore.'`) if `z.usp_AcquireSemaphore` returns `<= 0`.

## Transactions, permissions, and limits

- **Transaction-scoped**: Requires an active caller transaction (`@@trancount > 0`) to take effect; silently returns when `@@trancount = 0`.
- **Direct administrative updates**: If you perform manual maintenance updates on `z.TaskQueueBatch` or `z.TaskQueueTasks` for a live batch, wrap them in a transaction and call `z.usp_TaskQueueLockBatchForChange @BatchID` first so they serialize cleanly with active workers.
- **Permissions**: Requires `EXECUTE` on `z.usp_TaskQueueLockBatchForChange` and `z.usp_AcquireSemaphore`.

## Example

```sql
begin tran;
exec z.usp_TaskQueueLockBatchForChange @BatchID = @BatchID;
-- Perform serialized batch or task mutations here
commit;
```

## Dependencies

`z.usp_AcquireSemaphore`. Referenced by `z.usp_TaskQueueCreateBatch`, `z.usp_TaskQueueAddTask`, `z.usp_TaskQueueStartBatch`, `z.usp_TaskQueueStopBatch`, `z.usp_TaskQueueResumeBatch`, `z.usp_TaskQueueRestartBatch`, `z.usp_TaskQueueExecuteBatch`, and `z.usp_TaskQueueExecuteBatchWorker`.
