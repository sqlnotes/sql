# z.usp_SyncOne

[Sync](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_SyncOne.sql)

## Purpose and behavior

Executes one complete synchronization run for a single active sync configuration. This is the primary entry point for running a sync config on demand or from a scheduled job.

In Phase 1, `z.usp_SyncOne` runs strictly within the local SQL Server instance (within the same database or cross-database on the same instance). It rejects any configuration whose source or target `z.SyncConnection` has a non-null `ConnectionString`; non-null connection strings are reserved for the upcoming external Sync application for cross-server synchronization.

Execution flow for a matching active config:

1. Acquires a non-blocking semaphore (`z.Sync:<ConfigID>`, slot count `1`, `@LockTimeout = 0`, using `'Session'` when `@@trancount = 0` or `'Transaction'` when invoked inside an active caller transaction) so concurrent runs of the same config do not overlap.
2. When running outside an active transaction (`@@trancount = 0`), applies `pub.SourceTransactionIsolationLevel` to the session (`read uncommitted`, `read committed`, `repeatable read`, `serializable`, or `snapshot`); inside a caller transaction, inherits the caller's transaction isolation level.
3. Marks run start in `z.SyncProgress` via `z.usp_UpdateSyncProgress`.
4. When `@Param1` is non-null and the filter is `ChangeTracking` or `ChangeDataCapture`, ensures Change Tracking or Change Data Capture is enabled on the source table.
5. Evaluates the config's filter via `z.usp_SyncEvaluateFilter` (producing updated `@Param1`–`@Param6` and `@IsInitializationCompleted`).
6. When `z.SyncProgress` already holds a saved watermark (`Param4 is not null`) with `IsInitializationCompleted = 0` and interleaved delta is eligible (`InitDeltaIntervalInSecond > 0`, `InitializationScript is not null`, `BatchSize > 0`, non-`Snapshot`), keeps the saved `Param3`–`Param6` and `@IsInitializationCompleted = 0` while retaining the filter's `@Param1`/`@Param2`, then deploys target scripts via `z.usp_SyncDeployTarget`. Otherwise applies the filter's outputs, deploys target scripts when `@IsInitializationCompleted = 0`, and checkpoints initial `Param3`–`Param6` (`@SaveParameters = 1`) when interleaved delta is eligible and `@Param4 is not null`.
7. Selects `@InitializationScript` if `@IsInitializationCompleted = 0` and `@InitializationScript` is non-null; otherwise selects `@FilteredScript`.
8. Transfers rows and runs lifecycle hooks via `z.usp_SyncCopy` (with optional periodic interleaved deltas when `InitDeltaIntervalInSecond > 0`; see [Architecture and limitations](../architecture.md#copy-pipeline-and-lifecycle-hooks-zuspsynccopy)), skipping the copy call on zero-range Change Tracking deltas (`Param3 >= Param4`) when no `z.SyncConfigEvent` hooks exist for the config.
9. Persists `@Param3`–`@Param6`, `@EndDate`, and `@IsInitializationCompleted` via `z.usp_UpdateSyncProgress` (writing a `z.SyncHistory` row when `TotalRows > 0`) and accumulates copied rows into `@TotalRows`.
10. When a non-`Snapshot` initialization just completed (`0 -> 1`) and `@FilteredScript is not null`, marks a trailing delta start in `z.SyncProgress` and evaluates the filter. If it evaluates in delta mode, copies `@FilteredScript` and persists completion (writing a second `z.SyncHistory` row if rows were copied); otherwise closes the progress row while preserving the init watermarks. If the trailing delta fails or is cancelled, `IsInitializationCompleted = 1` remains saved so the next run executes delta-only.
11. Releases the `'Session'` semaphore when running outside a caller transaction (transaction-scoped semaphores release automatically when the caller commits or rolls back).

## Parameters and defaults

```text
@ConfigID int = null
@ConfigName nvarchar(300) = null
@RaiseError bit = 1
@TotalRows bigint = null output
```

- `@ConfigID` / `@ConfigName`: Identifies the config to run. At least one must be provided; `@ConfigID` takes precedence when both are supplied.
- `@RaiseError`: When `1` (default), rethrows any runtime error after rollback/savepoint recovery, error logging (when outside a transaction), and `'Session'` semaphore release. When `0`, logs the error (when committable) and returns normally unless the caller's transaction became uncommittable (`xact_state() = -1`).
- `@TotalRows`: Optional output parameter returning the total number of rows copied across the run (including any trailing delta after initialization).

## Results and side effects

No result set.

- If no active config (with active publication, source connection, and target connection) matches, prints `'Could not find an active Sync config.'` and returns without error.
- If another session already holds `z.Sync:<ConfigID>`, prints a message that the config is already running and returns without error.
- Updates `z.SyncProgress` at start, after each non-empty batch (through `z.usp_SyncCopy`), at mid-run watermark checkpoints during interleaved initialization, and upon completion or error.
- On error inside the run:
  - Outside a caller transaction (`@@trancount = 0`): rolls back any open transaction, resets transaction isolation level to `read committed`, records `z.fn_GetFullErrorMessage()` via `z.usp_UpdateSyncProgress`, releases the `'Session'` semaphore, and rethrows if `@RaiseError = 1`.
  - Inside a caller transaction (`@@trancount > 0`): rolls back only to an internal savepoint when `xact_state() = 1` (never rolling back the caller's outer transaction or modifying its isolation level), records the error via `z.usp_UpdateSyncProgress` when `@RaiseError = 0` and `xact_state() = 1`, and rethrows when `@RaiseError = 1` or `xact_state() = -1`.
- Throws error `50000` when:
  - Both `@ConfigID` and `@ConfigName` are null or blank.
  - Either the source or target connection has a non-null `ConnectionString`.

## Transactions, permissions, and limits

- **Caller transaction support**: Sets `nocount, xact_abort on`. May be called either outside a transaction (`@@trancount = 0`, using a `'Session'` semaphore and `pub.SourceTransactionIsolationLevel`) or inside an active caller transaction (`@@trancount > 0`, using a `'Transaction'` semaphore, inheriting the caller's isolation level, and using an internal `SAVE TRANSACTION` savepoint on error).
- **Local instance only (Phase 1)**: Source and target must reside on the local SQL Server instance (`ConnectionString is null` on both `z.SyncConnection` rows). Cross-server synchronization with a non-null `ConnectionString` is reserved for the upcoming external Sync application.
- **Session isolation level**: Outside a caller transaction, `SET TRANSACTION ISOLATION LEVEL` from `z.SyncPublication.SourceTransactionIsolationLevel` applies at procedure scope for the duration of `z.usp_SyncOne` and SQL Server restores the caller's isolation level automatically on exit (`CATCH` also resets to `read committed` before writing error progress). Inside a caller transaction, the caller's isolation level is preserved unchanged.
- **Concurrency**: Single-flight per config via `z.usp_AcquireSemaphore` (`@LockTimeout = 0`). When called outside a transaction (`@LockOwner = 'Session'`), if a client cancels or times out `z.usp_SyncOne`, SQL Server aborts T-SQL without running `CATCH`, leaving the session semaphore and `SESSION_CONTEXT` held until the connection closes/resets or calls [z.usp_SyncCleanup](z.usp_SyncCleanup.md) on the same session. When called inside a transaction (`@LockOwner = 'Transaction'`), the semaphore stays held for the caller's transaction (reusing an already-held transaction semaphore on the same connection).
- **Permissions**: Requires `EXECUTE` on the Sync and Semaphore procedures listed in Dependencies, `SELECT` on `z.SyncConfig`, `z.SyncFilter`, `z.SyncPublication`, `z.SyncConnection`, and `z.SyncProgress`, plus source/target permissions needed by filter evaluation, optional CT/CDC enablement, target deployment, and `z.usp_SyncCopy`.

## Example

```sql
exec z.usp_SyncOne @ConfigName = N'1:[dbo].[Orders]';
```

## Dependencies

`z.SyncConfig`, `z.SyncFilter`, `z.SyncPublication`, `z.SyncConnection`, `z.SyncProgress`, `z.usp_AcquireSemaphore`, `z.usp_ReleaseSemaphore`, `z.usp_UpdateSyncProgress`, `z.usp_SyncEnableChangeTracking`, `z.usp_SyncEnableChangeDataCapture`, `z.usp_SyncEvaluateFilter`, `z.usp_SyncDeployTarget`, `z.usp_SyncCopy`, `z.fn_GetFullErrorMessage`.
