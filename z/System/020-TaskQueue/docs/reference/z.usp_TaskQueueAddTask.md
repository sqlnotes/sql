# z.usp_TaskQueueAddTask

[TaskQueue](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_TaskQueueAddTask.sql)

## Purpose and behavior

Adds one task row to an existing `Draft` batch in [z.TaskQueueTasks](z.TaskQueueTasks.md).

Resolves the target batch via [z.usp_TaskQueueResolveBatch](z.usp_TaskQueueResolveBatch.md) (`@BatchID` takes precedence over `@BatchName`), acquires the batch change lock if inside a transaction, verifies the batch is `Draft`, computes defaults for omitted `@TaskID`, `@SortOrder`, `@TaskName`, and `@AvailableAtUTC`, and inserts the row under audit action `'AddTask'`. No target existence, procedure metadata, or payload validation is performed—the executor owns interpreting `@Parameters` at runtime.

## Parameters and defaults

```text
@ExecutorProcedure nvarchar(max)
@Parameters nvarchar(max) = null
@BatchID bigint = null
@BatchName nvarchar(128) = null
@TaskID int = null output
@TaskName nvarchar(128) = null
@Description nvarchar(max) = null
@SortOrder bigint = null
@MaxRetries int = 0
@CompletionCondition varchar(16) = 'Succeeded'
@RetryIntervalSecond int = 60
@AvailableAtUTC datetime2(7) = null
```

- `@ExecutorProcedure`: Stored procedure name to invoke (nonblank). Accepted as `nvarchar(max)` and stored in `z.TaskQueueTasks.ExecutorProcedure` (`nvarchar(300)`); values longer than 300 characters fail on insert. Use a schema-qualified name.
- `@Parameters`: Opaque text passed unchanged to the executor's `@Parameters nvarchar(max)` argument.
- `@BatchID` / `@BatchName`: Selects the target `Draft` batch. `@BatchID` takes priority when both are supplied.
- `@TaskID`: Optional input/output task ID. When `NULL`, assigns `isnull(max(TaskID), 0) + 1` within the batch and returns it via `OUTPUT`.
- `@TaskName`: Optional display name. When `NULL`, defaults to `N'Task - ' + convert(nvarchar(11), @TaskID)`. Duplicate names are allowed.
- `@Description`: Optional task description.
- `@SortOrder`: Execution stage. When `NULL`, assigns `isnull(max(SortOrder), 0) + 1` within the batch. Equal values can run in parallel; higher values wait for earlier groups.
- `@MaxRetries`: Additional attempts allowed after the initial attempt (`>= 0`, default `0`).
- `@CompletionCondition`: `'Succeeded'` (default), `'Failed'`, or `'Finished'`.
- `@RetryIntervalSecond`: Delay in seconds before retrying a failed attempt (`>= 0`, default `60`). A supplied `0` is stored as `1`.
- `@AvailableAtUTC`: Earliest UTC execution time. Defaults to `sysutcdatetime()` when `NULL`.

## Results and side effects

No result set.

- Inserts one `Pending` row into `z.TaskQueueTasks` under audit action `'AddTask'` and clears the audit action context on success or error.
- Throws error `50000` if neither `@BatchID` nor `@BatchName` is supplied, the batch does not exist, or the batch is not in `Draft` status.
- Raises table constraint or truncation errors for invalid `ExecutorProcedure`, `TaskName`, `CompletionCondition`, `MaxRetries`, `RetryIntervalSecond`, or duplicate `(BatchID, TaskID)`.

## Transactions, permissions, and limits

- **Caller transaction participation**: Sets `nocount on` only; does not begin, commit, or roll back transactions or change session settings. Use an explicit transaction so [z.usp_TaskQueueLockBatchForChange](z.usp_TaskQueueLockBatchForChange.md) serializes concurrent `TaskID` and `SortOrder` allocation; in autocommit mode, a competing insert can claim the same ID.
- **Required `SET` options**: Writing to `z.TaskQueueTasks` requires `ANSI_NULLS`, `ANSI_PADDING`, `ANSI_WARNINGS`, `ARITHABORT`, `CONCAT_NULL_YIELDS_NULL`, and `QUOTED_IDENTIFIER` `ON`, with `NUMERIC_ROUNDABORT OFF`.
- **Security**: Executors run with the worker's privileges; restrict who can call `z.usp_TaskQueueAddTask` or write to `z.TaskQueueTasks`.
- **Permissions**: Requires `EXECUTE` on `z.usp_TaskQueueAddTask`, `SELECT` on `z.TaskQueueBatch`, `SELECT`/`INSERT` on `z.TaskQueueTasks` (plus `INSERT` on `z.TaskQueueLog` via `z.TRI_TaskQueueTasks`).

## Example

```sql
declare @TaskID int;
exec z.usp_TaskQueueAddTask
	@BatchID = @BatchID,
	@TaskID = @TaskID output,
	@TaskName = N'Process Account 42',
	@SortOrder = 1,
	@ExecutorProcedure = N'dbo.usp_ProcessAccount',
	@Parameters = N'42',
	@MaxRetries = 2,
	@RetryIntervalSecond = 30;
```

## Dependencies

`z.TaskQueueBatch`, `z.TaskQueueTasks`, `z.usp_TaskQueueResolveBatch`, `z.usp_TaskQueueLockBatchForChange`, `z.usp_TaskQueueSetAction`.
