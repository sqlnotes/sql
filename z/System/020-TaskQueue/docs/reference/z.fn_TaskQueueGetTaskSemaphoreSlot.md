# z.fn_TaskQueueGetTaskSemaphoreSlot

[TaskQueue](../readme.md) | [Reference](readme.md) | [Source](../../modules/1010%20Functions/z.fn_TaskQueueGetTaskSemaphoreSlot.sql)

## Purpose and behavior

Scalar function that builds the fixed slot-1 SQL Server application-lock resource name for a task semaphore:

```text
1-z.TaskQueue.Task:<BatchID>:<TaskID>
```

Because `z.usp_AcquireSemaphore` prefixes single-slot resources with `1-`, [z.v_TaskQueueRunningTasks](z.v_TaskQueueRunningTasks.md) passes this resource name directly to `applock_mode` and `applock_test` to compute `IsTaskLockHeld`.

## Parameters and defaults

```text
@BatchID bigint
@TaskID int
```

- `@BatchID`: Owning batch identifier.
- `@TaskID`: Per-batch task identifier.

## Results and side effects

Returns `nvarchar(255)` (`N'1-' + z.fn_TaskQueueGetTaskSemaphore(@BatchID, @TaskID)`), or `NULL` if either input is `NULL`. Pure string formatting with no side effects.

## Transactions, permissions, and limits

- Requires `EXECUTE` on `z.fn_TaskQueueGetTaskSemaphoreSlot` and `z.fn_TaskQueueGetTaskSemaphore`.

## Example

```sql
select z.fn_TaskQueueGetTaskSemaphoreSlot(1001, 1);
-- Returns: N'1-z.TaskQueue.Task:1001:1'
```

## Dependencies

`z.fn_TaskQueueGetTaskSemaphore`. Referenced by `z.v_TaskQueueRunningTasks`.
