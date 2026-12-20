# z.usp_SyncPublication

[Sync](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_SyncPublication.sql)

## Purpose and behavior

Runs [z.usp_SyncOne](z.usp_SyncOne.md) once for every active config belonging to a same-instance Sync publication, orchestrating initialization and incremental tasks concurrently through the `010-Jobs` WorkerPool.

Execution flow for a matching active publication:

1. Validates autocommit mode (`@@trancount = 0`, `IMPLICIT_TRANSACTIONS OFF`), parameters, publication/connection active status, and local-instance endpoints (`ConnectionString is null` on both source and target `z.SyncConnection` rows).
2. Acquires a non-blocking session semaphore (`z.SyncPublication:<PublicationID>`, slot count `1`, `@LockTimeout = 0`) so concurrent runs for the same publication do not overlap.
3. Queries [z.v_SyncProgress](z.v_SyncProgress.md) for active configs (`PublicationID = @PublicationID and IsActive = 1`). Inactive configs are skipped and do not consume worker slots. `SyncIntervalInSecond` is not evaluated; every invocation scans all active configs once and exits when finished.
4. Splits active configs strictly by `IsInitializationCompleted`:
   - `IsInitializationCompleted = 0` → `Init` group, bounded by `min(init count, publication MaxInitializationTasks[, @MaxInitializationTasks])`.
   - `IsInitializationCompleted = 1` → `Incr` group, bounded by `min(incremental count, publication MaxIncrementalTasks[, @MaxIncrementalTasks])`.
   - A group with zero configs creates zero task procedures and zero Agent jobs.
5. Runs inline on the caller's session when total effective workers across both groups equals `1` (no temporary task procedures, no `CONTEXT_INFO`, and no SQL Server Agent requirement).
6. Otherwise allocates one WorkerPool `@ActionID` (`z.usp_WorkerPoolGetNames`), generates self-dropping task procedures calling `z.usp_SyncOne @ConfigID = <id>, @RaiseError = 0`, launches each non-empty group (`Init` and/or `Incr`) with `z.usp_WorkerPoolStart @Wait = 0`, and waits for all groups to complete via `z.usp_WorkerPoolWait` (which clears `CONTEXT_INFO` and runs `z.usp_WorkerPoolCleanup`).
7. When `@RaiseError = 1`, inspects `z.SyncProgress` for any config in the run that recorded an error (`CurrentError is not null and CurrentErrorDate >= @RunStartTime`) or did not finish cleanly (`StartDate >= @RunStartTime and EndDate is null`) and raises a summary error `50000`.
8. Releases the publication semaphore on both normal completion and error.

## Parameters and defaults

```text
@PublicationID int = null
@PublicationName nvarchar(128) = null
@MaxInitializationTasks int = null
@MaxIncrementalTasks int = null
@RaiseError bit = 1
```

- `@PublicationID` / `@PublicationName`: Identifies the publication to run. At least one must be provided; if both are supplied, they must refer to the same publication.
- `@MaxInitializationTasks`: Optional positive cap for the initialization WorkerPool group. Values higher than `z.SyncPublication.MaxInitializationTasks` are capped at the publication's configured maximum.
- `@MaxIncrementalTasks`: Optional positive cap for the incremental WorkerPool group. Values higher than `z.SyncPublication.MaxIncrementalTasks` are capped at the publication's configured maximum.
- `@RaiseError`: When `1` (default), raises summary error `50000` if one or more configs failed during the run (after all other configs finish and the publication semaphore is released). When `0`, returns normally while individual errors remain recorded in `z.SyncProgress`.

## Results and side effects

No result set.

- If no active publication (with active source and target connections) matches, prints `'Could not find an active Sync publication.'` and returns without error.
- If another session already holds `z.SyncPublication:<PublicationID>`, prints a message that the publication is already running and returns without error.
- If the publication has no active configs in `z.v_SyncProgress`, prints `'No active Sync configs found for publication.'`, releases the semaphore, and returns without error.
- Throws error `50000` when:
  - Called inside an active transaction or with `IMPLICIT_TRANSACTIONS ON`.
  - Both `@PublicationID` and `@PublicationName` are null or blank, or they refer to different publications.
  - `@MaxInitializationTasks` or `@MaxIncrementalTasks` is specified and `<= 0`.
  - Either source or target connection has a non-null `ConnectionString`.
  - Parallel execution is needed (`effective workers > 1`) and SQL Server Agent is not running or not visible to the caller.
  - `@RaiseError = 1` and one or more configs failed or did not finish cleanly during the run.

## Transactions, permissions, and limits

- **Autocommit required**: Sets `nocount, xact_abort on` and rejects active caller transactions (`@@trancount > 0`) and `IMPLICIT_TRANSACTIONS ON`.
- **Single-flight per publication**: Serialized via session semaphore `z.SyncPublication:<PublicationID>` (`@LockTimeout = 0`). When invoked from a SQL Server Agent job, stopping or cancelling the job terminates its session and releases the lock automatically; if cancelled interactively on an open client connection, close or reset that connection to release the session lock.
- **Concurrent standalone `z.usp_SyncOne` calls**: Individual configs remain protected by `z.usp_SyncOne`'s `z.Sync:<ConfigID>` semaphore, so avoid starting standalone `z.usp_SyncOne` runs for configs in the same publication while `z.usp_SyncPublication` is running. A standalone run that starts after `z.usp_SyncPublication` and is still in progress (`EndDate is null`) when the publication finishes is skipped by `z.usp_SyncOne` and can be reported as an unfinished run when `@RaiseError = 1`.
- **WorkerPool and `CONTEXT_INFO`**: Multi-worker runs rely on `010-Jobs` WorkerPool (`z.usp_WorkerPoolGetNames`, `z.usp_WorkerPoolStart`, `z.usp_WorkerPoolWait`, `z.usp_WorkerPoolCleanup`) and overwrite and clear the caller session's `CONTEXT_INFO`.
- **Permissions**: Requires `EXECUTE` on `z.usp_SyncOne`, the System semaphore procedures, and `010-Jobs` WorkerPool procedures, `SELECT` on `z.SyncPublication`, `z.SyncConnection`, `z.v_SyncProgress`, and `z.SyncProgress`, plus `CREATE PROCEDURE` / `DROP PROCEDURE` in schema `z`, SQL Server Agent permissions, and `VIEW SERVER STATE` (SQL Server 2019) or `VIEW SERVER PERFORMANCE STATE` (SQL Server 2022+) when running with multiple workers.

## Example

```sql
exec z.usp_SyncPublication @PublicationName = N'SalesToReporting';
```

## Dependencies

`z.SyncPublication`, `z.SyncConnection`, `z.v_SyncProgress`, `z.SyncProgress`, `z.usp_SyncOne`, `z.usp_AcquireSemaphore`, `z.usp_ReleaseSemaphore`, `z.fn_IsSQLAgentRunning`, `z.usp_WorkerPoolGetNames`, `z.usp_WorkerPoolStart`, `z.usp_WorkerPoolWait`, `z.usp_WorkerPoolCleanup`.
