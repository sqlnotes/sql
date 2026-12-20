# z.TraceEvent

[Trace](../readme.md) | [Reference](readme.md) | [Source](../../baseline/2020%20Tables/z.TraceEvent.sql)

## Purpose and behavior

Stores the set of SQL Server Trace event classes configured for each registered trace in [z.Trace](z.Trace.md). Each row pairs a native `TraceID` with a SQL Trace `EventID` from `sys.trace_events` (exposed by [z.v_TraceEvent](z.v_TraceEvent.md)).

Modify event selections through [z.usp_TraceAddEvents](z.usp_TraceAddEvents.md) and [z.usp_TraceRemoveEvents](z.usp_TraceRemoveEvents.md) before the first [z.usp_TraceStart](z.usp_TraceStart.md) attempt. Once native event bindings begin on SQL Server, changing the event selection requires closing and recreating the trace.

## Columns and defaults

| Column | Type | Required | Default and meaning |
| --- | --- | --- | --- |
| TraceID | int | Yes | Native SQL Server trace ID matching [z.Trace](z.Trace.md) |
| EventID | int | Yes | SQL Server Trace event class ID (`sys.trace_events.trace_event_id`) |

## Constraints and operational limits

- **Primary key**: `PK_z_TraceEvent` on `(TraceID, EventID)`.
- **No physical foreign keys**: Relies on the Trace procedures to maintain consistency with [z.Trace](z.Trace.md) and [z.TraceEventColumn](z.TraceEventColumn.md) and to delete rows on [z.usp_TraceClose](z.usp_TraceClose.md) or [z.usp_TraceCleanup](z.usp_TraceCleanup.md).
- **Direct DML discouraged**: Updating this table directly does not synchronize native SQL Trace event bindings or column selections.

## Dependencies

Logically associated with [z.Trace](z.Trace.md) and [z.TraceEventColumn](z.TraceEventColumn.md). Managed by [z.usp_TraceAddEvents](z.usp_TraceAddEvents.md), [z.usp_TraceRemoveEvents](z.usp_TraceRemoveEvents.md), [z.usp_TraceStart](z.usp_TraceStart.md), [z.usp_TraceClose](z.usp_TraceClose.md), and [z.usp_TraceCleanup](z.usp_TraceCleanup.md); read by [z.fn_BuildQueryCreateTrace](z.fn_BuildQueryCreateTrace.md).
