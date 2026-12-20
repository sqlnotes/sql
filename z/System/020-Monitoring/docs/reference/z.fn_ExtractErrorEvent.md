# z.fn_ExtractErrorEvent

[Monitoring](../readme.md) | [Reference](readme.md) | [Source](../../modules/1010%20Functions/z.fn_ExtractErrorEvent.sql)

## Purpose and behavior

Decodes Extended Events `RingBufferTarget` XML containing `error_reported` events into typed rows with UTC timestamps, error metadata, session context, and the original event XML (`EventBody`). Used by [z.usp_CollectErrorEvents](z.usp_CollectErrorEvents.md) to populate [z.ErrorEvent](z.ErrorEvent.md), or called directly when inspecting an exported or live ring-buffer XML payload.

This is a pure XML inline table-valued decoder: it does not read server DMVs, create or start sessions, deduplicate repeated events, or write to any table.

## Parameters and defaults

```text
@TargetData xml
```

No default. Supply XML with a `RingBufferTarget` root element. Passing `NULL` or XML without matching `error_reported` events returns zero rows.

## Results and side effects

Returns one row per `RingBufferTarget/event[@name = 'error_reported']` node with 21 columns matching [z.ErrorEvent](z.ErrorEvent.md):

`EventDateUTC` (`datetime`), `EventName` (`nvarchar(128)`), `EventSequence` (`bigint`), `ErrorNumber` (`int`), `Severity` (`int`), `State` (`int`), `IsUserDefined` (`bit`), `ErrorCategory` (`int`), `ErrorCategoryText` (`nvarchar(100)`), `ErrorDestination` (`int`), `ErrorDestinationText` (`nvarchar(100)`), `IsIntercepted` (`bit`), `ErrorMessage` (`nvarchar(max)`), `SQLText` (`nvarchar(max)`), `SessionServerPrincipalName` (`nvarchar(128)`), `ServerInstanceName` (`nvarchar(128)`), `DatabaseName` (`nvarchar(128)`), `ContextInfo` (`varchar(512)`), `HostName` (`nvarchar(128)`), `ApplicationName` (`nvarchar(128)`), and `EventBody` (`xml`).

No write side effects.

## Transactions, permissions, and limits

- **Read-only**: No DMV access or server permissions required; requires only `SELECT` permission on the function.
- **Timestamp precision**: `EventDateUTC` converts the ISO-8601 `@timestamp` attribute to UTC at SQL `datetime` precision; `EventBody` retains the full original timestamp.
- **Absent payloads**: Missing optional `<data>` or `<action>` elements return `NULL`.

## Example

```sql
declare @TargetData xml;

select @TargetData = cast(t.target_data as xml)
from sys.dm_xe_sessions s
	inner join sys.dm_xe_session_targets t on t.event_session_address = s.address
where s.name = N'SchemaZ Error Events'
	and t.target_name = N'ring_buffer';

select top (20) EventDateUTC, ErrorNumber, Severity, DatabaseName, ErrorMessage
from z.fn_ExtractErrorEvent(@TargetData)
order by EventDateUTC desc;
```

## Dependencies

No table or DMV dependencies; uses built-in XML methods and type conversions only.
