# z.usp_SyncOne

[Sync](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_SyncOne.sql)

## Purpose and behavior

Executes one complete synchronization run for a single active sync configuration. This is the primary entry point for running a sync config on demand or from a scheduled job.

In Phase 1, `z.usp_SyncOne` runs strictly within the local SQL Server instance (within the same database or cross-database on the same instance). It rejects any configuration whose source or target `z.SyncConnection` has a non-null `ConnectionString`; non-null connection strings are reserved for the upcoming external Sync application for cross-server synchronization.

Execution flow for a matching active config:

1. Acquires a non-blocking session semaphore (`z.Sync:<ConfigID>`, slot count `1`, `@LockTimeout = 0`) so concurrent runs of the same config do not overlap.
2. Applies `pub.SourceTransactionIsolationLevel` to the session (`read uncommitted`, `read committed`, `repeatable read`, `serializable`, or `snapshot`).
3. Marks run start in `z.SyncProgress` via `z.usp_UpdateSyncProgress`.
4. When `@Param1` is non-null and the filter is `ChangeTracking` or `ChangeDataCapture`, ensures Change Tracking or Change Data Capture is enabled on the source table.
5. Evaluates the config's filter via `z.usp_SyncEvaluateFilter`.
6. When `@IsInitializationCompleted = 0`, deploys stored target scripts via `z.usp_SyncDeployTarget`.
7. Selects `@InitializationScript` if `@IsInitializationCompleted = 0` and `@InitializationScript` is non-null; otherwise selects `@FilteredScript`.
8. Transfers rows and runs lifecycle hooks via `z.usp_SyncCopy`.
9. Persists final `@Param3`–`@Param6`, `@EndDate`, and `@IsInitializationCompleted` via `z.usp_UpdateSyncProgress` and releases the semaphore.

## Parameters and defaults

```text
@ConfigID int = null
@ConfigName nvarchar(300) = null
@RaiseError bit = 1
```

- `@ConfigID` / `@ConfigName`: Identifies the config to run. At least one must be provided; `@ConfigID` takes precedence when both are supplied.
- `@RaiseError`: When `1` (default), rethrows any runtime error after rolling back, logging the error to `z.SyncProgress`, and releasing the semaphore. When `0`, logs the error and returns normally.

## Results and side effects

No result set.

- If no active config (with active publication, source connection, and target connection) matches, prints `'Could not find an active Sync config.'` and returns without error.
- If another session already holds `z.Sync:<ConfigID>`, prints a message that the config is already running and returns without error.
- Updates `z.SyncProgress` at start, after each non-empty batch (through `z.usp_SyncCopy`), and upon completion or error.
- On error inside the run: rolls back any open transaction, resets transaction isolation level to `read committed`, records `z.fn_GetFullErrorMessage()` via `z.usp_UpdateSyncProgress`, releases the semaphore, and rethrows if `@RaiseError = 1`.
- Throws error `50000` when:
  - Called inside an active transaction (`@@trancount > 0`).
  - Both `@ConfigID` and `@ConfigName` are null or blank.
  - Either the source or target connection has a non-null `ConnectionString`.

## Transactions, permissions, and limits

- **No caller transaction**: Sets `nocount, xact_abort on` and rejects execution when `@@trancount > 0`.
- **Local instance only (Phase 1)**: Source and target must reside on the local SQL Server instance (`ConnectionString is null` on both `z.SyncConnection` rows). Cross-server synchronization with a non-null `ConnectionString` is reserved for the upcoming external Sync application.
- **Session isolation level**: The isolation level set from `z.SyncPublication.SourceTransactionIsolationLevel` remains active on the caller's session after a successful run (it is reset to `read committed` only in the `CATCH` path).
- **Concurrency**: Single-flight per config via `z.usp_AcquireSemaphore` (`@LockOwner = 'Session'`, `@LockTimeout = 0`).
- **Permissions**: Requires `EXECUTE` on the Sync and Semaphore procedures listed in Dependencies, `SELECT` on `z.SyncConfig`, `z.SyncFilter`, `z.SyncPublication`, and `z.SyncConnection`, plus source/target permissions needed by filter evaluation, optional CT/CDC enablement, target deployment, and `z.usp_SyncCopy`.

## Example

```sql
exec z.usp_SyncOne @ConfigName = N'1:[dbo].[Orders]';
```

## Dependencies

`z.SyncConfig`, `z.SyncFilter`, `z.SyncPublication`, `z.SyncConnection`, `z.usp_AcquireSemaphore`, `z.usp_ReleaseSemaphore`, `z.usp_UpdateSyncProgress`, `z.usp_SyncEnableChangeTracking`, `z.usp_SyncEnableChangeDataCapture`, `z.usp_SyncEvaluateFilter`, `z.usp_SyncDeployTarget`, `z.usp_SyncCopy`, `z.fn_GetFullErrorMessage`.
