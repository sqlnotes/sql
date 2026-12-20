# z.v_BackupRestoreRequests

[Backup](../readme.md) | [Reference](readme.md) | [Source](../../modules/1020%20Views/z.v_BackupRestoreRequests.sql)

## Purpose and behavior

Reports one row per visible currently executing native `BACKUP%` or `RESTORE%` request from `sys.dm_exec_requests`, enriched with session metadata from `sys.dm_exec_sessions`, current statement text from `sys.dm_exec_sql_text`, and human-readable durations via `z.fn_FormatDurationMilliseconds`.

Use this view to monitor live progress, waits, I/O counters, and blocking sessions for active native backup or restore commands.

## Columns and defaults

| Column | Type | Meaning |
| --- | --- | --- |
| Command | nvarchar(32) | Native request command matching `BACKUP%` or `RESTORE%` |
| Status | nvarchar(30) | Current request status (`running`, `runnable`, `suspended`, etc.) |
| ExecutionDatabaseName | nvarchar(128) | Current execution database context (`db_name(r.database_id)`), which may be `master` or the helper database rather than the restore target |
| PercentComplete | real | Native progress percentage for the current command |
| StartTime | datetime | Request start timestamp |
| ElapsedTimeMs | int | Total elapsed time in milliseconds |
| ElapsedDuration | nvarchar(max) | Human-readable elapsed duration (`days hh:mm:ss.fff`) |
| EstimatedCompletionTimeMs | bigint | Native diagnostic estimate of remaining time in milliseconds |
| EstimatedRemainingDuration | nvarchar(max) | Human-readable estimated remaining duration |
| WaitType | nvarchar(60) | Current wait type, if suspended |
| WaitTimeMs | int | Current wait time in milliseconds |
| WaitDuration | nvarchar(max) | Human-readable wait duration |
| WaitResource | nvarchar(256) | Current wait resource description |
| CpuTimeMs | int | CPU time consumed in milliseconds |
| CpuDuration | nvarchar(max) | Human-readable CPU duration |
| Reads, Writes, LogicalReads | bigint | Physical reads, writes, and logical reads for the request |
| StatementText | nvarchar(max) | Currently executing SQL statement extracted using `statement_start_offset` and `statement_end_offset` |
| HostName, ProgramName, LoginName | nvarchar(128) | Client host, application, and login name from `sys.dm_exec_sessions` |
| SessionID | smallint | Session ID (`session_id`) |
| RequestID | int | Request ID (`request_id`) |
| ExecutionDatabaseID | smallint | Execution database ID (`database_id`) |
| BlockingSessionID | smallint | Blocking session ID (`0` when not blocked) |

## Constraints and operational limits

- **Single-command progress only**: `PercentComplete` and `EstimatedCompletionTimeMs` reflect the currently executing native `BACKUP` or `RESTORE` command, not an entire multi-step restore sequence. Estimated completion time is a native diagnostic estimate and may be `0` or inaccurate.
- **Execution context vs. restore target**: `ExecutionDatabaseName` is the session's current database context (`master` or the Schema Z database), not an inferred restore destination.
- **Absence of rows**: Returning zero rows means no visible active request is running, not that an operation succeeded. Inspect [z.BackupRestoreHistory](z.BackupRestoreHistory.md) for completed and failed runs.
- **Permissions and sensitivity**: Viewing other sessions normally requires `VIEW SERVER STATE` on SQL Server 2019 and `VIEW SERVER PERFORMANCE STATE` on SQL Server 2022 or later. `StatementText` can include media paths or sensitive arguments; grant access accordingly.

## Example

```sql
select
	SessionID, Command, Status, PercentComplete,
	ElapsedDuration, EstimatedRemainingDuration, WaitType,
	BlockingSessionID, LoginName, StatementText
from z.v_BackupRestoreRequests
order by StartTime;
```

## Dependencies

`sys.dm_exec_requests`, `sys.dm_exec_sessions`, `sys.dm_exec_sql_text`, `z.fn_FormatDurationMilliseconds`.

See Microsoft's [sys.dm_exec_requests](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-views/sys-dm-exec-requests-transact-sql) reference.
