# z.v_TraceOwned

[Trace](../readme.md) | [Reference](readme.md) | [Source](../../modules/1020%20Views/z.v_TraceOwned.sql)

## Purpose and behavior

Lists registered framework traces created by the current connection, exposing the same status and destination columns as [z.v_Trace](z.v_Trace.md). Ownership is matched on both `CreatorSessionID = @@spid` and `CreatorLoginTime` from `sys.dm_exec_sessions`, so traces left behind by an earlier disconnected session that previously used the same `@@spid` are excluded.

Use this view to see which traces will be affected when omitting `@TraceID` and `@TraceName` on [z.usp_TraceCollectAndClose](z.usp_TraceCollectAndClose.md), [z.usp_TraceStop](z.usp_TraceStop.md), or [z.usp_TraceClose](z.usp_TraceClose.md).

## Columns and defaults

| Column | Type | Required | Default and meaning |
| --- | --- | --- | --- |
| TraceID | int | Yes | Native SQL Server trace ID |
| Name | nvarchar(128) | Yes | Registered trace name |
| Description | nvarchar(max) | No | Optional trace description |
| CreationDate | datetime | Yes | Registration creation timestamp |
| ModificationDate | datetime | Yes | Most recent metadata modification timestamp |
| CreatorSessionID | int | Yes | Current connection's session ID (`@@spid`) |
| CreatorLoginTime | datetime | Yes | Current connection's `login_time` |
| ReceivingTable | nvarchar(128) | Yes | Destination table name for collected events |
| Status | varchar(16) | Yes | Live native status (`Running`, `Stopped`, or `Not Available`) |

## Constraints and operational limits

- **Session scope**: Returns only traces owned by the active connection's `(@@spid, login_time)` pair.
- **Permissions**: Queries `sys.dm_exec_sessions` for the current session (`session_id = @@spid`) and inherits `sys.traces` visibility from [z.v_Trace](z.v_Trace.md).

## Example

```sql
select TraceID, Name, Status, ReceivingTable
from z.v_TraceOwned
order by TraceID;
```

## Dependencies

[z.v_Trace](z.v_Trace.md), `sys.dm_exec_sessions`.
