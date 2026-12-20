# z.TraceTrigger

[Trace](../readme.md) | [Reference](readme.md) | [Source](../../baseline/2020%20Tables/z.TraceTrigger.sql)

## Purpose and behavior

Stores stored-procedure callback registrations invoked by [z.usp_TraceCollectAndClose](z.usp_TraceCollectAndClose.md) after an event row is inserted into a trace's receiving table. Despite the table name, these rows are framework callback registrations rather than SQL Server DML triggers.

Each callback executes inside the collector's current batch transaction and receives named parameters `@TraceSequence bigint`, `@TraceID int`, and `@EventName nvarchar(128)`. An `EventName` of `all` overrides event-specific registrations for the same trace.

Manage registrations while the trace is stopped using [z.usp_TraceSetTrigger](z.usp_TraceSetTrigger.md) and [z.usp_TraceRemoveTrigger](z.usp_TraceRemoveTrigger.md).

## Columns and defaults

| Column | Type | Required | Default and meaning |
| --- | --- | --- | --- |
| TraceID | int | Yes | Native SQL Server trace ID matching [z.Trace](z.Trace.md) |
| EventName | nvarchar(128) | Yes | SQL Trace event name or `all` for a trace-wide callback |
| ProcedureName | nvarchar(517) | Yes | Schema-qualified stored procedure name to invoke after inserting a matching event |

## Constraints and operational limits

- **Primary key**: `PK_z_TraceTrigger` on `(TraceID, EventName)`.
- **No physical foreign keys**: Removed automatically when the owning trace is closed via [z.usp_TraceClose](z.usp_TraceClose.md) or reaped via [z.usp_TraceCleanup](z.usp_TraceCleanup.md).
- **Transaction discipline**: Registered callback procedures must not commit or roll back the collector's transaction.
- **Direct DML discouraged**: Use [z.usp_TraceSetTrigger](z.usp_TraceSetTrigger.md) and [z.usp_TraceRemoveTrigger](z.usp_TraceRemoveTrigger.md) so trace ownership, stopped state, and procedure name validation are enforced.

## Dependencies

Logically associated with [z.Trace](z.Trace.md). Managed by [z.usp_TraceSetTrigger](z.usp_TraceSetTrigger.md), [z.usp_TraceRemoveTrigger](z.usp_TraceRemoveTrigger.md), [z.usp_TraceClose](z.usp_TraceClose.md), and [z.usp_TraceCleanup](z.usp_TraceCleanup.md); read by [z.usp_TraceCollectAndClose](z.usp_TraceCollectAndClose.md) and [z.fn_BuildQueryCreateTrace](z.fn_BuildQueryCreateTrace.md).
