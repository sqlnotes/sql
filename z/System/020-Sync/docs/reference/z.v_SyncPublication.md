# z.v_SyncPublication

[Sync](../readme.md) | [Reference](readme.md) | [Source](../../modules/1020%20Views/z.v_SyncPublication.sql)

## Purpose and behavior

Summarizes every publication in [z.SyncPublication](z.SyncPublication.md) together with its source and target [z.SyncConnection](z.SyncConnection.md) names and database names, effective `IsActive` status, total and active config counts, and real-time lock-based running status.

Running status is evaluated non-blockingly using SQL Server's `applock_mode()` and `applock_test()` functions against the publication semaphore (`1-z.SyncPublication:<PublicationID>`) and each child config semaphore (`1-z.Sync:<ConfigID>`). Both `Session`-owned and `Transaction`-owned locks are detected across both the calling session and other sessions, so `IsRunning = 1` matches the exact running-sync condition that blocks [z.usp_SyncRemovePublication](z.usp_SyncRemovePublication.md).

## Columns and defaults

| Column | Type | Meaning |
| --- | --- | --- |
| PublicationID | int | Primary key from `z.SyncPublication` |
| Name | nvarchar(128) | Publication name |
| Description | nvarchar(max) | Optional publication description |
| SourceConnectionID | int | Source connection ID |
| SourceConnectionName | nvarchar(128) | Source connection name from `z.SyncConnection` |
| SourceDatabaseName | sysname | Source database name from `z.SyncConnection` (`NULL` for `local`) |
| SourceTransactionIsolationLevel | varchar(32) | Source isolation level configured on the publication |
| TargetConnectionID | int | Target connection ID |
| TargetConnectionName | nvarchar(128) | Target connection name from `z.SyncConnection` |
| TargetDatabaseName | sysname | Target database name from `z.SyncConnection` (`NULL` for `local`) |
| MaxInitializationTasks | int | Maximum concurrent initialization tasks configured on the publication |
| MaxIncrementalTasks | int | Maximum concurrent incremental tasks configured on the publication |
| SyncIntervalInSecond | int | Configured interval in seconds between sync runs |
| IsActive | bit | Effective active flag (`pub.IsActive & sc.IsActive & tc.IsActive`) |
| ConfigCount | int | Total `z.SyncConfig` rows belonging to the publication |
| ActiveConfigCount | int | Count of configs whose effective `IsActive` (`config & publication & source & target`) is `1` |
| IsPublicationRunning | bit | `1` when the publication semaphore `1-z.SyncPublication:<PublicationID>` is held (for example, by `z.usp_SyncPublication`); otherwise `0` |
| RunningConfigCount | int | Number of configs in the publication whose `1-z.Sync:<ConfigID>` semaphore is currently held (by WorkerPool workers or standalone `z.usp_SyncOne` runs) |
| IsRunning | bit | `1` when `IsPublicationRunning = 1` or `RunningConfigCount > 0`; otherwise `0` |

## Constraints and operational limits

- **No elevated DMV permissions**: Because lock inspection uses `applock_mode()` and `applock_test()` instead of `sys.dm_tran_locks`, callers need only `SELECT` on `z.v_SyncPublication` (no `VIEW SERVER STATE` or `VIEW SERVER PERFORMANCE STATE`).
- **Boolean and count reporting only**: `applock_mode()` and `applock_test()` report whether a semaphore is held, not which `session_id` holds it. To inspect per-config session IDs and progress details, query [z.v_SyncProgress](z.v_SyncProgress.md).
- **Read-only**: `z.v_SyncPublication` is a read-only reporting view with no `INSTEAD OF` trigger.
- **Unheld session locks after client cancellation**: If a standalone session holding a `'Session'`-scoped Sync semaphore was cancelled without closing or calling [z.usp_SyncCleanup](z.usp_SyncCleanup.md), the lock remains held until cleanup or disconnect, and `z.v_SyncPublication` reflects that held lock accurately.

## Example

```sql
select PublicationID, Name, SourceDatabaseName, TargetDatabaseName,
       IsActive, ConfigCount, ActiveConfigCount,
       IsPublicationRunning, RunningConfigCount, IsRunning
from z.v_SyncPublication
order by PublicationID;
```

## Dependencies

`z.SyncPublication`, `z.SyncConnection`, `z.SyncConfig`.
