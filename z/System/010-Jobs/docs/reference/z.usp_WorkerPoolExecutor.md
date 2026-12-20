# z.usp_WorkerPoolExecutor

[Jobs](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_WorkerPoolExecutor.sql)

## Purpose and behavior

Claims and executes generated task procedures for an active WorkerPool action (optionally scoped to `@Group`). Invoked automatically by each temporary SQL Server Agent worker job started by [z.usp_WorkerPoolStart](z.usp_WorkerPoolStart.md), or inline by `z.usp_WorkerPoolStart` when `@Wait = 1` and effective worker count is `1`.

For each matching procedure in schema `z` (`usp_WorkerPool_<32 hex digits>_Task_[<Group>_]*`) in ascending name order:

1. Checks [z.fn_WorkerPoolIsParentActive](z.fn_WorkerPoolIsParentActive.md)`(@ActionID)`. If `0`, exits immediately so workers stop when the parent request ends or is cancelled.
2. Attempts to claim the task with a non-blocking session semaphore (`z.WorkerPoolTask:<object_id>`, `@TotalCount = 1`, `@LockTimeout = 0`). If another worker already holds the slot, skips to the next task.
3. Re-checks parent activity and verifies the procedure's `object_id` still exists before executing `exec [z].<TaskName>`.
4. Rolls back any transaction left open by the task. If the task throws an unhandled error, rolls back, prints `z.fn_GetFullErrorMessage()`, and continues to the next task.
5. Drops the task procedure if it did not already drop itself, then releases the session semaphore.

## Parameters and defaults

```text
@ActionID uniqueidentifier,
@Group nvarchar(20) = null
```

- `@ActionID`: WorkerPool action identifier. If `NULL`, returns immediately without error.
- `@Group`: Optional group label (`nvarchar(20)`). Trimmed; blank becomes `NULL`. When non-null, may contain only ASCII letters, digits, and hyphens (`[0-9A-Za-z-]`).

## Results and side effects

No result set of its own (individual task procedures should avoid returning unexpected result sets).

- Executes and drops matching task procedures in schema `z`.
- Prints `z.fn_GetFullErrorMessage()` when a task procedure throws an unhandled error, without aborting remaining tasks.
- Throws error `50000` if called inside an open transaction (`@@trancount > 0`), with `IMPLICIT_TRANSACTIONS` enabled, or with invalid `@Group` characters.

## Transactions, permissions, and limits

- **Autocommit required**: Sets `nocount, xact_abort on` and `cursor_close_on_commit off`; rejects open transactions or `IMPLICIT_TRANSACTIONS ON`.
- **Permissions**: The worker job login (or inline caller) requires `VIEW SERVER STATE` (SQL Server 2019) / `VIEW SERVER PERFORMANCE STATE` (SQL Server 2022+) for `z.fn_WorkerPoolIsParentActive`, `EXECUTE` on `z.usp_AcquireSemaphore`, `z.usp_ReleaseSemaphore`, `z.fn_GetFullErrorMessage`, and the generated task procedures, plus permission to `DROP PROCEDURE` in schema `z`.
- **Inline `CONTEXT_INFO` caveat**: When running inline on the parent session, generated task procedures must not overwrite `CONTEXT_INFO`, or `z.fn_WorkerPoolIsParentActive` will return `0` and terminate the loop early.

## Example

```sql
-- Normally invoked by temporary WorkerPool Agent jobs or z.usp_WorkerPoolStart:
exec z.usp_WorkerPoolExecutor
	@ActionID = @ActionID,
	@Group = N'Init';
```

## Dependencies

[z.fn_WorkerPoolIsParentActive](z.fn_WorkerPoolIsParentActive.md), `z.usp_AcquireSemaphore`, `z.usp_ReleaseSemaphore`, `z.fn_GetFullErrorMessage`, `sys.procedures`.
