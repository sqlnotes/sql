# z.fn_TaskQueueGetTaskSemaphore

[TaskQueue](../readme.md) | [Reference](readme.md) | [Source](../../modules/1010%20Functions/z.fn_TaskQueueGetTaskSemaphore.sql)

## Purpose and behavior

Scalar function that builds the logical per-task execution semaphore name passed to `z.usp_AcquireSemaphore` and `z.usp_ReleaseSemaphore`:

```text
z.TaskQueue.Task:<BatchID>:<TaskID>
```

[z.usp_TaskQueueExecuteBatchWorker](z.usp_TaskQueueExecuteBatchWorker.md) acquires a single session-owned slot (`@TotalCount = 1`, `@LockOwner = 'Session'`, `@LockTimeout = 0`) on this semaphore before claiming a task attempt, protecting single-attempt ownership and enabling crash recovery.

## Parameters and defaults

```text
@BatchID bigint
@TaskID int
```

- `@BatchID`: Owning batch identifier.
- `@TaskID`: Per-batch task identifier.

## Results and side effects

Returns `nvarchar(200)` (`N'z.TaskQueue.Task:' + convert(nvarchar(20), @BatchID) + N':' + convert(nvarchar(11), @TaskID)`), or `NULL` if either input is `NULL`. Pure string formatting with no side effects.

## Transactions, permissions, and limits

- Requires `EXECUTE` on `z.fn_TaskQueueGetTaskSemaphore`.
- Avoid manually acquiring or releasing TaskQueue task semaphores on live batches, as recovery relies on them to distinguish active workers from disconnected sessions.

## Example

```sql
select z.fn_TaskQueueGetTaskSemaphore(1001, 1);
-- Returns: N'z.TaskQueue.Task:1001:1'
```

## Dependencies

None. Referenced by `z.fn_TaskQueueGetTaskSemaphoreSlot` and `z.usp_TaskQueueExecuteBatchWorker`.
