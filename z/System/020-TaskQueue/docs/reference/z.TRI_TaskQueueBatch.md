# z.TRI_TaskQueueBatch

[TaskQueue](../readme.md) | [Reference](readme.md) | [Source](../../modules/1050%20Triggers/z.TRI_TaskQueueBatch.sql)

## Purpose and behavior

`AFTER INSERT, UPDATE, DELETE` trigger on [z.TaskQueueBatch](z.TaskQueueBatch.md) that writes one audit row per affected batch to [z.TaskQueueLog](z.TaskQueueLog.md) within the same transaction.

For each affected row, the trigger records `TaskID = NULL`, `ExecutionID = coalesce(i.ExecutionID, d.ExecutionID)`, connection metadata (`original_login()`, `app_name()`, `host_name()`, `@@spid`), and full JSON before/after images (`FOR JSON PATH, INCLUDE_NULL_VALUES, WITHOUT_ARRAY_WRAPPER`) of all operational columns in `z.TaskQueueBatch`.

## Action and correlation resolution

- Reads `SESSION_CONTEXT(N'z.TaskQueue.Action')` (set by [z.usp_TaskQueueSetAction](z.usp_TaskQueueSetAction.md)). When `NULL` or empty, defaults to `'DirectInsert'`, `'DirectUpdate'`, or `'DirectDelete'`.
- Reads `SESSION_CONTEXT(N'z.TaskQueue.ActionID')`. When `NULL` or not a valid `uniqueidentifier`, generates a new `newid()` shared across all rows changed by that statement.
- Returns immediately when both `inserted` and `deleted` are empty (zero-row DML).

## Transactions, permissions, and limits

- Sets `nocount, xact_abort on`.
- Runs inside the modifying DML transaction; rolled-back batch changes leave no entries in `z.TaskQueueLog`.
- `BeforeJson` is `NULL` for inserts; `AfterJson` is `NULL` for deletes.
- On [z.usp_TaskQueueRestartBatch](z.usp_TaskQueueRestartBatch.md), the batch `UPDATE` logs the new `ExecutionID` in `z.TaskQueueLog.ExecutionID` and `AfterJson` while preserving the previous `ExecutionID` in `BeforeJson`.

## Dependencies

`z.TaskQueueBatch`, `z.TaskQueueLog`.
