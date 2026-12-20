# z.v_ActiveSessions

[Monitoring](../readme.md) | [Reference](readme.md) | [Source](../../modules/1020%20Views/z.v_ActiveSessions.sql)

## Purpose and behavior

Shows currently executing requests other than the calling session (`r.session_id <> @@SPID`), joined with session, connection, active snapshot transaction, SQL text, XML query plan, and blocking-session details. Use it to diagnose slow requests and blocking chains in real time, or persist snapshots to [z.ActiveSessions](z.ActiveSessions.md) via [z.usp_TakeSnapshotActiveSessions](z.usp_TakeSnapshotActiveSessions.md).

If you do not need XML query plans—or want to avoid `sys.dm_exec_query_plan` overhead—query [z.v_ActiveSessionsNoPlan](z.v_ActiveSessionsNoPlan.md) instead.

## Columns and defaults

| Column | Source / meaning |
| --- | --- |
| SessionID, StartDate, BlockerSessionID, DurationInSecond | Request session ID, start time, blocking session ID, and elapsed seconds (`datediff(second, start_time, getdate())`) |
| Status, Command, WaitType, WaitTime, WaitResource, LastWaitType | Request status, command, and wait state (`WaitTime` in milliseconds) |
| CPU, Reads, Writes, LogicalReads, TotalElapsedTime | Execution resource metrics (`CPU` and `TotalElapsedTime` in milliseconds) |
| DatabaseName, SQLText, QueryPlan | Context database name, batch SQL text (`sys.dm_exec_sql_text`), and XML execution plan (`sys.dm_exec_query_plan`) |
| GrantedMemory, NestedLevel, RowCount, OpenTranCount, TransactionIsolationLevel, ExecutingManagedCode | Memory grant (pages), nesting level, row count, open transactions, isolation level code, and managed-code flag |
| MaxVersionTraversed, AverageVersionChainTraversed, TranDurationInSecond | Snapshot-transaction version-chain and elapsed-duration metrics from `sys.dm_tran_active_snapshot_database_transactions` (`NULL` when no matching snapshot transaction exists) |
| LoginName, HostName, HostAddress, ApplicationName | Request session client identity |
| BlockerLoginName, BlockerHostName, BlockerAddress, BlockerApplicationName | Blocking session client identity |
| BlockerQuery | Blocker's active batch text, or its most recent batch text (`most_recent_sql_handle`) when sleeping |
| BlockerLastExecutedCommand | Blocker's last submitted input buffer command (`sys.dm_exec_input_buffer`) |

## Constraints and operational limits

- **Permissions**: Requires `VIEW SERVER STATE` on SQL Server 2019, or `VIEW SERVER PERFORMANCE STATE` on SQL Server 2022 and later (including access to the blocker's input buffer).
- **Self-exclusion**: Always excludes `@@SPID`; an empty result can mean no other visible requests are running.
- **Row multiplicity**: Multiple matching snapshot transactions, blocker requests, or connections for a session can produce more than one row for the same request.
- **Blocker text caveats**: `BlockerQuery` and `BlockerLastExecutedCommand` do not identify the exact statement that acquired a lock or prove that the command completed. Missing or negative system blocker IDs leave blocker columns `NULL`.

## Example

```sql
select SessionID, BlockerSessionID, DurationInSecond, WaitType, DatabaseName, SQLText, BlockerQuery
from z.v_ActiveSessions
order by DurationInSecond desc;
```

## Dependencies

`sys.dm_exec_requests`, `sys.dm_exec_sessions`, `sys.dm_exec_connections`, `sys.dm_tran_active_snapshot_database_transactions`, `sys.dm_exec_sql_text`, `sys.dm_exec_query_plan`, `sys.dm_exec_input_buffer`.
