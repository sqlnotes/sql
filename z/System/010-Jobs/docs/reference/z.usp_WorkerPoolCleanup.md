# z.usp_WorkerPoolCleanup

[Jobs](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_WorkerPoolCleanup.sql)

## Purpose and behavior

Removes idle temporary SQL Server Agent worker jobs and leftover generated task procedures from completed or abandoned WorkerPool actions in the current database.

When `@ActionID` is supplied, inspects only that action. When `@ActionID` is `NULL`, discovers all WorkerPool actions in the current database from matching `z.usp_WorkerPool_<32 hex digits>_Task_*` procedures and `z_(<DatabaseName>)_WorkerPool_<32 hex digits>_*` Agent jobs.

For each candidate action:

1. Skips the action if [z.fn_WorkerPoolIsParentActive](z.fn_WorkerPoolIsParentActive.md)`(@PoolActionID) = 1` or any matching worker job currently reports [z.fn_IsSQLJobRunning](z.fn_IsSQLJobRunning.md)`(job_id) = 1`.
2. Removes each non-running matching Agent job across all groups via [z.usp_RemoveServiceJob](z.usp_RemoveServiceJob.md) (best-effort per job).
3. Re-checks parent activity and running worker jobs; if still inactive, claims each leftover task procedure's non-blocking session semaphore (`z.WorkerPoolTask:<object_id>`), drops the procedure if it still exists, and releases the semaphore.

## Parameters and defaults

```text
@ActionID uniqueidentifier = null
```

- `@ActionID`: Specific WorkerPool action to clean up, or `NULL` (default) to sweep all abandoned WorkerPool actions in the current database.

## Results and side effects

No result set.

- Deletes idle temporary worker Agent jobs owned by the current database via `z.usp_RemoveServiceJob`.
- Drops leftover `z.usp_WorkerPool_<32 hex digits>_Task_*` procedures in schema `z`.
- Best-effort per job and per procedure: individual removal or drop failures are caught and rolled back without aborting cleanup of remaining items.
- Throws error `50000` if called inside an open transaction (`@@trancount > 0`) or with `IMPLICIT_TRANSACTIONS` enabled.

## Transactions, permissions, and limits

- **Autocommit required**: Sets `nocount, xact_abort on` and `cursor_close_on_commit off`; rejects open transactions or `IMPLICIT_TRANSACTIONS ON`.
- **Safe to schedule**: Because active parents and running worker jobs are skipped and each task procedure drop is guarded by its semaphore, `z.usp_WorkerPoolCleanup` (with `@ActionID = null`) can be run periodically or on demand to reclaim artifacts left by killed or crashed parent sessions.
- **Permissions**: Requires `VIEW SERVER STATE` (SQL Server 2019) / `VIEW SERVER PERFORMANCE STATE` (SQL Server 2022+) for parent/job activity checks, `msdb` job deletion rights via `z.usp_RemoveServiceJob`, `EXECUTE` on `z.usp_AcquireSemaphore`/`z.usp_ReleaseSemaphore`, and `ALTER` (or `CONTROL`) on schema `z` to drop task procedures.

## Example

```sql
-- Clean up a specific action
exec z.usp_WorkerPoolCleanup @ActionID = @ActionID;

-- Sweep all abandoned WorkerPool actions in the current database
exec z.usp_WorkerPoolCleanup;
```

## Dependencies

[z.fn_WorkerPoolIsParentActive](z.fn_WorkerPoolIsParentActive.md), [z.fn_IsSQLJobRunning](z.fn_IsSQLJobRunning.md), [z.usp_RemoveServiceJob](z.usp_RemoveServiceJob.md), `z.usp_AcquireSemaphore`, `z.usp_ReleaseSemaphore`, `msdb.dbo.sysjobs`, `sys.procedures`.
