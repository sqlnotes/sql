# z.usp_SyncCleanup

[Sync](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_SyncCleanup.sql)

## Purpose and behavior

Cleans up leftover session state on the current SQL Server connection after a `z.usp_SyncOne` execution is interrupted by client cancellation or a query timeout. Client attention aborts T-SQL immediately without entering `CATCH`, which can leave a session-scoped `z.Sync:<ConfigID>` semaphore lock, `SESSION_CONTEXT(N'z.Sync.IsInitializationCompleted')`, and a `Running` row in `z.SyncProgress` if the connection stays open.

When called on the same connection that holds the interrupted Sync lock, `z.usp_SyncCleanup`:

1. Resolves the target config(s) whose session semaphore (`z.Sync:<ConfigID>`) is currently held by `@@spid` (matching `@ConfigID` or `@ConfigName` when supplied, or all active/inactive configs in `z.SyncConfig` when both are omitted).
2. If the current session does not hold a matching Sync session lock, returns silently without modifying `z.SyncProgress` or `SESSION_CONTEXT`.
3. For each matching config held by `@@spid`, marks any still-`Running` `z.SyncProgress` row (`EndDate is null` and `SourceSessionID = @@spid`) as `Failed` via `z.usp_UpdateSyncProgress` (preserving saved watermarks and `IsInitializationCompleted`), releases the session semaphore via `z.usp_ReleaseSemaphore`, and clears `SESSION_CONTEXT(N'z.Sync.IsInitializationCompleted')` to `NULL`.

## Parameters and defaults

```text
@ConfigID int = null
@ConfigName nvarchar(300) = null
```

- `@ConfigID` / `@ConfigName`: Optional filter selecting a single config to clean up (`@ConfigID` takes precedence when both are supplied). When both are `null` or blank, cleans up every Sync config whose session lock is currently held by `@@spid`.

## Results and side effects

No result set.

- If `@ConfigName` does not match any `z.SyncConfig` row, or if the calling session does not hold the target Sync session semaphore, returns silently as a no-op.
- When the calling session holds a matching Sync session semaphore, releases it (allowing other sessions to run `z.usp_SyncOne` immediately), marks any `@@spid`-owned `Running` progress row as `Failed` without altering saved `Param3`–`Param6` or `IsInitializationCompleted`, and clears `SESSION_CONTEXT(N'z.Sync.IsInitializationCompleted')` to `NULL`.

## Transactions, permissions, and limits

- **Same-session requirement**: SQL Server does not allow one session to release another session's `Session`-scoped application lock. Call `z.usp_SyncCleanup` on the same open connection that was cancelled (for example, in a client timeout/cancel handler or SSMS session). Calling it from a different session is a silent no-op; if the cancelled connection is closed or reset by connection pooling, SQL Server releases the session lock automatically.
- **Permissions**: Requires `SELECT` on `z.SyncConfig` and `z.SyncProgress`, `EXECUTE` on `z.usp_ReleaseSemaphore`, `z.usp_UpdateSyncProgress`, `sys.sp_releaseapplock`, and `sys.sp_set_session_context`.

## Example

```sql
-- Clean up all interrupted Sync locks held by the current open connection
exec z.usp_SyncCleanup;

-- Or target a specific config on the current open connection
exec z.usp_SyncCleanup @ConfigName = N'1:[dbo].[Orders]';
```

## Dependencies

`z.SyncConfig`, `z.SyncProgress`, `z.usp_ReleaseSemaphore`, `z.usp_UpdateSyncProgress`.
