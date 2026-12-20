# z.usp_TaskQueueSetAction

[TaskQueue](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_TaskQueueSetAction.sql)

## Purpose and behavior

Sets or clears the `z.TaskQueue.Action` and `z.TaskQueue.ActionID` keys in SQL Server `SESSION_CONTEXT` so [z.TRI_TaskQueueBatch](z.TRI_TaskQueueBatch.md) and [z.TRI_TaskQueueTasks](z.TRI_TaskQueueTasks.md) tag subsequent committed DML with a meaningful operation name and correlation identifier in [z.TaskQueueLog](z.TaskQueueLog.md).

Passing `NULL` clears the corresponding key; calling `exec z.usp_TaskQueueSetAction;` with no arguments clears both keys.

## Parameters and defaults

```text
@Action nvarchar(64) = null
@ActionID uniqueidentifier = null
```

- `@Action`: Optional operation label (up to `64` characters). When `NULL` or empty, triggers fall back to `'DirectInsert'`, `'DirectUpdate'`, or `'DirectDelete'`.
- `@ActionID`: Optional correlation GUID grouping multiple DML statements under one logical operation. When `NULL`, triggers generate a new `newid()` per statement.

## Results and side effects

No result set. Updates only `SESSION_CONTEXT` for the current session via `sys.sp_set_session_context`.

## Transactions, permissions, and limits

- **Session scope**: `SESSION_CONTEXT` persists across transactions on the same connection until overwritten, cleared, or connection reset. Always clear the keys (`exec z.usp_TaskQueueSetAction;`) in both normal and `CATCH` paths after custom maintenance writes.
- **Diagnostic metadata**: Action labels are diagnostic and not a security boundary.
- **Permissions**: Requires `EXECUTE` on `z.usp_TaskQueueSetAction`.

## Example

```sql
declare @ActionID uniqueidentifier = newid();
exec z.usp_TaskQueueSetAction @Action = N'ManualReconcile', @ActionID = @ActionID;
-- ... perform audited DML on z.TaskQueueBatch or z.TaskQueueTasks ...
exec z.usp_TaskQueueSetAction;
```

## Dependencies

`sys.sp_set_session_context`. Referenced by `z.usp_TaskQueueCreateBatch`, `z.usp_TaskQueueAddTask`, `z.usp_TaskQueueStartBatch`, `z.usp_TaskQueueStopBatch`, `z.usp_TaskQueueResumeBatch`, `z.usp_TaskQueueRestartBatch`, `z.usp_TaskQueueExecuteBatch`, and `z.usp_TaskQueueExecuteBatchWorker`.
