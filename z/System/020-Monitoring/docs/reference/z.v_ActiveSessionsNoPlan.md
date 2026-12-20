# z.v_ActiveSessionsNoPlan

[Monitoring](../readme.md) | [Reference](readme.md) | [Source](../../modules/1020%20Views/z.v_ActiveSessionsNoPlan.sql)

## Purpose and behavior

Returns the exact same columns, types, and order as [z.v_ActiveSessions](z.v_ActiveSessions.md), except `QueryPlan` is always a typed `NULL` (`cast(null as xml)`) and `sys.dm_exec_query_plan` is never called. Use it when you need lightweight live request and blocking visibility without XML plan extraction overhead (also used by [z.usp_TakeSnapshotActiveSessionsForFileAutoGrow](z.usp_TakeSnapshotActiveSessionsForFileAutoGrow.md)).

## Columns and defaults

Identical column list, types, and meanings to [z.v_ActiveSessions](z.v_ActiveSessions.md), with `QueryPlan` always `NULL`.

## Constraints and operational limits

- **Permissions**: Requires `VIEW SERVER STATE` on SQL Server 2019, or `VIEW SERVER PERFORMANCE STATE` on SQL Server 2022 and later.
- **Behavior**: All request, self-exclusion (`@@SPID`), row-multiplicity, snapshot-transaction, blocker, and input-buffer rules match [z.v_ActiveSessions](z.v_ActiveSessions.md).

## Example

```sql
select SessionID, BlockerSessionID, DurationInSecond, WaitType, DatabaseName, SQLText
from z.v_ActiveSessionsNoPlan
order by DurationInSecond desc;
```

## Dependencies

`sys.dm_exec_requests`, `sys.dm_exec_sessions`, `sys.dm_exec_connections`, `sys.dm_tran_active_snapshot_database_transactions`, `sys.dm_exec_sql_text`, `sys.dm_exec_input_buffer`.
