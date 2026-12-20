# z.TraceEventColumn

[Trace](../readme.md) | [Reference](readme.md) | [Source](../../baseline/2020%20Tables/z.TraceEventColumn.sql)

## Purpose and behavior

Stores the output columns selected for each event on a registered trace. Each row binds a `TraceID`, an `EventID` from [z.TraceEvent](z.TraceEvent.md), and a `ColumnID` from `sys.trace_columns` (exposed by [z.v_TraceColumn](z.v_TraceColumn.md) and [z.v_TraceEventColumn](z.v_TraceEventColumn.md)).

When [z.usp_TraceCollectAndClose](z.usp_TraceCollectAndClose.md) creates or extends the trace's receiving table, it uses the configured columns in this table to determine which event payload columns to materialize. `SPID` is retained automatically where supported by the event.

Manage rows through [z.usp_TraceAddEvents](z.usp_TraceAddEvents.md), [z.usp_TraceAddColumns](z.usp_TraceAddColumns.md), and [z.usp_TraceRemoveColumns](z.usp_TraceRemoveColumns.md) before the first [z.usp_TraceStart](z.usp_TraceStart.md) attempt.

## Columns and defaults

| Column | Type | Required | Default and meaning |
| --- | --- | --- | --- |
| TraceID | int | Yes | Native SQL Server trace ID matching [z.Trace](z.Trace.md) |
| EventID | int | Yes | SQL Server Trace event class ID matching [z.TraceEvent](z.TraceEvent.md) |
| ColumnID | int | Yes | SQL Server Trace column ID (`sys.trace_columns.trace_column_id`) |

## Constraints and operational limits

- **Primary key**: `PK_z_TraceEventColumn` on `(TraceID, EventID, ColumnID)`.
- **No physical foreign keys**: Consistency with [z.Trace](z.Trace.md) and [z.TraceEvent](z.TraceEvent.md) is enforced by the Trace procedures.
- **Direct DML discouraged**: Direct edits bypass event-column compatibility checks and do not synchronize native SQL Trace bindings.

## Dependencies

Logically associated with [z.Trace](z.Trace.md) and [z.TraceEvent](z.TraceEvent.md). Managed by [z.usp_TraceAddEvents](z.usp_TraceAddEvents.md), [z.usp_TraceRemoveEvents](z.usp_TraceRemoveEvents.md), [z.usp_TraceAddColumns](z.usp_TraceAddColumns.md), [z.usp_TraceRemoveColumns](z.usp_TraceRemoveColumns.md), [z.usp_TraceStart](z.usp_TraceStart.md), [z.usp_TraceClose](z.usp_TraceClose.md), and [z.usp_TraceCleanup](z.usp_TraceCleanup.md); read by [z.usp_TraceCollectAndClose](z.usp_TraceCollectAndClose.md) and [z.fn_BuildQueryCreateTrace](z.fn_BuildQueryCreateTrace.md).
