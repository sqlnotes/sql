# z.fn_ExtractLongRunningQueryEvent

[Monitoring](../readme.md) | [Reference](readme.md) | [Source](../../modules/1010%20Functions/z.fn_ExtractLongRunningQueryEvent.sql)

## Purpose and behavior

Decodes Extended Events `RingBufferTarget` XML containing query-completion events (`rpc_completed`, `sql_batch_completed`, `sp_statement_completed`, `sql_statement_completed`) into typed rows with UTC timestamps, execution metrics, SQL text, session context, and the original event XML (`EventBody`). Used by [z.usp_CollectLongRunningQueryEvents](z.usp_CollectLongRunningQueryEvents.md) to populate [z.LongRunningQueryEvent](z.LongRunningQueryEvent.md), or called directly when inspecting ring-buffer XML.

`SQLText` prefers the `statement` data field, falling back to `batch_text`, and then to the `sql_text` action. `DurationInMS` converts microsecond `duration` values to milliseconds (`duration / 1000.0`); `CPU` retains the source event's native units. This is a pure XML inline table-valued decoder with no server access or write side effects.

## Parameters and defaults

```text
@TargetData xml
```

No default. Supply XML with a `RingBufferTarget` root element. Passing `NULL` or XML without matching completion events returns zero rows.

## Results and side effects

Returns one row per matching `RingBufferTarget/event` node with 19 columns matching [z.LongRunningQueryEvent](z.LongRunningQueryEvent.md):

`EventDateUTC` (`datetime`), `EventName` (`nvarchar(128)`), `EventSequence` (`bigint`), `SessionID` (`int`), `CPU` (`bigint`), `DurationInMS` (`numeric(38,3)`), `PhysicalReads` (`bigint`), `LogicalReads` (`bigint`), `Writes` (`bigint`), `RowCount` (`bigint`), `ConnectionResetOption` (`nvarchar(50)`), `ObjectName` (`nvarchar(128)`), `SQLText` (`nvarchar(max)`), `ServerPrincipalName` (`nvarchar(128)`), `DatabaseName` (`nvarchar(128)`), `ContextInfo` (`varchar(512)`), `HostName` (`nvarchar(128)`), `ApplicationName` (`nvarchar(128)`), and `EventBody` (`xml`).

No write side effects.

## Transactions, permissions, and limits

- **Read-only**: No DMV access or server permissions required; requires only `SELECT` permission on the function.
- **Timestamp precision**: `EventDateUTC` converts `@timestamp` to UTC at SQL `datetime` precision; `EventBody` retains the full original timestamp.
- **Absent payloads**: Optional absent data or action elements return `NULL`.

## Example

```sql
declare @TargetData xml;

select @TargetData = cast(t.target_data as xml)
from sys.dm_xe_sessions s
	inner join sys.dm_xe_session_targets t on t.event_session_address = s.address
where s.name = N'SchemaZ Long Running Query Events'
	and t.target_name = N'ring_buffer';

select top (20) EventDateUTC, EventName, DurationInMS, CPU, LogicalReads, DatabaseName, SQLText
from z.fn_ExtractLongRunningQueryEvent(@TargetData)
order by DurationInMS desc;
```

## Dependencies

No table or DMV dependencies; uses built-in XML methods and type conversions only.
