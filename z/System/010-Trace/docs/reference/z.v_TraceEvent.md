# z.v_TraceEvent

[Trace](../readme.md) | [Reference](readme.md) | [Source](../../modules/1020%20Views/z.v_TraceEvent.sql)

## Purpose and behavior

Lists every SQL Server Trace event class available on the current instance together with its category name. Use complete `EventName` values from this view when calling [z.usp_TraceAddEvents](z.usp_TraceAddEvents.md), [z.usp_TraceRemoveEvents](z.usp_TraceRemoveEvents.md), [z.usp_TraceSetTrigger](z.usp_TraceSetTrigger.md), and [z.usp_TraceRemoveTrigger](z.usp_TraceRemoveTrigger.md).

## Columns and defaults

| Column | Type | Required | Default and meaning |
| --- | --- | --- | --- |
| TraceEventID | smallint | Yes | SQL Server Trace event class ID (`sys.trace_events.trace_event_id`) |
| CategoryName | nvarchar(128) | Yes | Event category name (`sys.trace_categories.name`) |
| EventName | nvarchar(128) | Yes | Complete event name (`sys.trace_events.name`) used in Trace procedure selectors |

## Constraints and operational limits

- **Instance-dependent catalog**: Event classes reflect `sys.trace_categories` and `sys.trace_events` on the hosting SQL Server instance.
- **Exact names required**: Trace procedures match complete event names (trimmed and deduplicated) and reject unknown or partial names.

## Example

```sql
select TraceEventID, CategoryName, EventName
from z.v_TraceEvent
where CategoryName = N'TSQL'
order by EventName;
```

## Dependencies

`sys.trace_categories`, `sys.trace_events`.
