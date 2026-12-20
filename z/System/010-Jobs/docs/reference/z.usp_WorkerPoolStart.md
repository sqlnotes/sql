# z.usp_WorkerPoolStart

[Jobs](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_WorkerPoolStart.sql)

## Purpose and behavior

Creates and starts temporary SQL Server Agent worker jobs to execute generated task procedures for an `@ActionID` (optionally scoped to a `@Group`), and optionally waits for completion and cleans up.

Execution behavior:

1. Counts matching procedures in schema `z` whose name starts with `usp_WorkerPool_<32 hex digits>_Task_[<Group>_]` (binary comparison) and has a non-empty suffix.
2. If zero matching task procedures exist, clears `CONTEXT_INFO` only when `@Wait = 1` and returns immediately.
3. Computes `@EffectiveWorkerCount = min(@WorkerCount, task count)` and refreshes `CONTEXT_INFO` via [z.fn_WorkerPoolParentContext](z.fn_WorkerPoolParentContext.md).
4. **Inline fast path**: When `@Wait = 1` and `@EffectiveWorkerCount = 1`, executes [z.usp_WorkerPoolExecutor](z.usp_WorkerPoolExecutor.md) directly on the caller's session without creating SQL Server Agent jobs, clears `CONTEXT_INFO`, and calls [z.usp_WorkerPoolCleanup](z.usp_WorkerPoolCleanup.md).
5. **Parallel Agent worker path**: When `@Wait = 0` or `@EffectiveWorkerCount > 1`, validates that the complete Agent job name fits SQL Agent's 128-character limit and that [z.fn_IsSQLAgentRunning](z.fn_IsSQLAgentRunning.md) returns `1`. Creates `@EffectiveWorkerCount` unscheduled, self-deleting Agent jobs (`@CreateSchedule = 0`, `@DeleteAfterExecution = 3`, `@SetJobOwnerToSA = 0`) named `WorkerPool_<32 hex digits>_[<Group>_]<n>` running `z.usp_WorkerPoolExecutor`, starts each job via `msdb.dbo.sp_start_job`, and—when `@Wait = 1`—delegates waiting, `CONTEXT_INFO` clearing, and cleanup to [z.usp_WorkerPoolWait](z.usp_WorkerPoolWait.md).

When orchestrating multiple concurrent groups under one `@ActionID`, call `z.usp_WorkerPoolStart` with `@Group` and `@Wait = 0` for each group, then call [z.usp_WorkerPoolWait](z.usp_WorkerPoolWait.md) once to wait across all groups and clean up.

## Parameters and defaults

```text
@ActionID uniqueidentifier,
@WorkerCount int,
@Group nvarchar(20) = null,
@Wait bit = 1
```

- `@ActionID`: Action identifier returned by [z.usp_WorkerPoolGetNames](z.usp_WorkerPoolGetNames.md). Must not be `NULL`.
- `@WorkerCount`: Maximum number of concurrent workers to start for this call. Must be positive (`> 0`).
- `@Group`: Optional group label (`nvarchar(20)`). Trimmed; blank becomes `NULL`. When non-null, may contain only ASCII letters, digits, and hyphens (`[0-9A-Za-z-]`).
- `@Wait`: `1` (default, also used when `NULL`) waits until workers finish, clears `CONTEXT_INFO`, and runs cleanup. `0` starts the group's Agent jobs and returns immediately with `CONTEXT_INFO` still set so the caller can launch additional groups before calling `z.usp_WorkerPoolWait`.

## Results and side effects

No result set. Does not inspect or rethrow errors from individual task procedures or worker jobs.

- Creates and starts up to `min(@WorkerCount, task count)` temporary SQL Server Agent jobs (unless the inline fast path is taken).
- Clears `CONTEXT_INFO` and calls `z.usp_WorkerPoolCleanup` when `@Wait = 1` or when an error is caught (including invalid `@WorkerCount` or `@Group`).
- Throws error `50000` when:
  - Called inside an open transaction (`@@trancount > 0`) or with `IMPLICIT_TRANSACTIONS` enabled.
  - `@ActionID` is `NULL`, `@WorkerCount <= 0`, or `@Group` contains invalid characters.
  - The complete Agent job name (`z_(<DatabaseName>)_WorkerPool_<32 hex digits>_[<Group>_]<n>`) exceeds 128 UTF-16 code units.
  - SQL Server Agent is not running or not visible (`z.fn_IsSQLAgentRunning() <> 1`).

## Transactions, permissions, and limits

- **Autocommit required**: Must run with `@@trancount = 0` and `IMPLICIT_TRANSACTIONS OFF`.
- **Single-pool vs. multi-group**: Do not mix `@Wait = 0` and `@Wait = 1` on the same `@ActionID`; when using multiple groups, pass `@Wait = 0` to every `z.usp_WorkerPoolStart` call and finish with `z.usp_WorkerPoolWait`.
- **Permissions**: Requires `EXECUTE` on the WorkerPool and Jobs procedures listed in Dependencies, `msdb` permissions to create and start jobs (`msdb.dbo.sp_start_job`), and `VIEW SERVER STATE` (SQL Server 2019) / `VIEW SERVER PERFORMANCE STATE` (SQL Server 2022+) for `z.fn_IsSQLAgentRunning`.

## Example

```sql
-- Single pool (waits and cleans up automatically)
exec z.usp_WorkerPoolStart
	@ActionID = @ActionID,
	@WorkerCount = 4;

-- Multi-group pool under one ActionID
exec z.usp_WorkerPoolStart @ActionID = @ActionID, @WorkerCount = 2, @Group = N'Init', @Wait = 0;
exec z.usp_WorkerPoolStart @ActionID = @ActionID, @WorkerCount = 4, @Group = N'Incr', @Wait = 0;
exec z.usp_WorkerPoolWait @ActionID = @ActionID;
```

## Dependencies

[z.fn_WorkerPoolParentContext](z.fn_WorkerPoolParentContext.md), [z.fn_IsSQLAgentRunning](z.fn_IsSQLAgentRunning.md), [z.usp_CreateServiceJob](z.usp_CreateServiceJob.md), [z.usp_WorkerPoolExecutor](z.usp_WorkerPoolExecutor.md), [z.usp_WorkerPoolWait](z.usp_WorkerPoolWait.md), [z.usp_WorkerPoolCleanup](z.usp_WorkerPoolCleanup.md), `msdb.dbo.sp_start_job`, `sys.procedures`.
