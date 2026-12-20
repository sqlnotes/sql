# z.v_Trace

[Trace](../readme.md) | [Reference](readme.md) | [Source](../../modules/1020%20Views/z.v_Trace.sql)

## Purpose and behavior

Lists every registered framework trace in [z.Trace](z.Trace.md) together with its live native SQL Server trace status from `sys.traces`. Use this view to inspect registered trace IDs, owner connections, receiving tables, and whether each trace is currently running, stopped, or no longer present as a rowset trace on the server.

To limit results to traces owned by the current connection, query [z.v_TraceOwned](z.v_TraceOwned.md) instead.

## Columns and defaults

| Column | Type | Required | Default and meaning |
| --- | --- | --- | --- |
| TraceID | int | Yes | Native SQL Server trace ID from `z.Trace` |
| Name | nvarchar(128) | Yes | Registered trace name |
| Description | nvarchar(max) | No | Optional trace description |
| CreationDate | datetime | Yes | Registration creation timestamp |
| ModificationDate | datetime | Yes | Most recent metadata modification timestamp |
| CreatorSessionID | int | Yes | Session ID (`@@spid`) of the creating connection |
| CreatorLoginTime | datetime | Yes | Login timestamp of the creating connection |
| ReceivingTable | nvarchar(128) | Yes | Destination table name for collected events |
| Status | varchar(16) | Yes | Derived live status: `Running` (`sys.traces.status = 1`), `Stopped` (`status = 0`), or `Not Available` when no matching open rowset trace without a stop time is visible |

## Constraints and operational limits

- **Trace visibility**: `Status` depends on visibility into `sys.traces`. Without `ALTER TRACE` or server trace-view permissions, `sys.traces` may return no rows and `Status` reports `Not Available`.
- **Rowset filter**: Only joins `sys.traces` rows where `is_rowset = 1` and `stop_time is null`.
- **Read-only view**: Modify trace registrations and states through the Trace lifecycle procedures rather than DML against the view.

## Example

```sql
select TraceID, Name, Status, CreatorSessionID, CreatorLoginTime, ReceivingTable
from z.v_Trace
order by TraceID;
```

## Dependencies

[z.Trace](z.Trace.md), `sys.traces`.
