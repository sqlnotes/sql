# z.TRI_TaskQueueTasks

[TaskQueue](../readme.md) | [Reference](readme.md) | [Source](../../modules/1050%20Triggers/z.TRI_TaskQueueTasks.sql)

## Purpose and behavior

`AFTER INSERT, UPDATE, DELETE` trigger on [z.TaskQueueTasks](z.TaskQueueTasks.md) that writes one audit row per affected task to [z.TaskQueueLog](z.TaskQueueLog.md) within the same transaction.

For each affected row, the trigger joins to [z.TaskQueueBatch](z.TaskQueueBatch.md) to stamp the batch's current `ExecutionID`, captures connection metadata (`original_login()`, `app_name()`, `host_name()`, `@@spid`), and serializes all 21 operational columns of `z.TaskQueueTasks` (including `Parameters` and `NULL` values, excluding the derived `CompletionState` column) into `BeforeJson` and `AfterJson` (`FOR JSON PATH, INCLUDE_NULL_VALUES, WITHOUT_ARRAY_WRAPPER`).

## Action and correlation resolution

- Reads `SESSION_CONTEXT(N'z.TaskQueue.Action')` (set by [z.usp_TaskQueueSetAction](z.usp_TaskQueueSetAction.md)). When `NULL` or empty, defaults to `'DirectInsert'`, `'DirectUpdate'`, or `'DirectDelete'`.
- Reads `SESSION_CONTEXT(N'z.TaskQueue.ActionID')`. When `NULL` or not a valid `uniqueidentifier`, generates a new `newid()` shared across all rows changed by that statement.
- Returns immediately when both `inserted` and `deleted` are empty (zero-row DML).

## Transactions, permissions, and limits

- Sets `nocount, xact_abort on`.
- Runs inside the modifying DML transaction; rolled-back task changes leave no entries in `z.TaskQueueLog`.
- `BeforeJson` is `NULL` for inserts; `AfterJson` is `NULL` for deletes.
- Because `z.TaskQueueTasks.Parameters` is included verbatim in `BeforeJson`/`AfterJson`, avoid storing sensitive credentials in task parameters.

## Dependencies

`z.TaskQueueTasks`, `z.TaskQueueBatch`, `z.TaskQueueLog`.
