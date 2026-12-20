# z.LongRunningQueryEvent

[Monitoring](../readme.md) | [Reference](readme.md) | [Source](../../baseline/2020%20Tables/z.LongRunningQueryEvent.sql)

## Purpose and behavior

Stores decoded slow query completion events collected by [z.usp_CollectLongRunningQueryEvents](z.usp_CollectLongRunningQueryEvents.md) from the `SchemaZ Long Running Query Events` Extended Events session via [z.fn_ExtractLongRunningQueryEvent](z.fn_ExtractLongRunningQueryEvent.md). Each row preserves typed execution metrics, session context, SQL text, and the original event XML (`EventBody`).

Because the session captures `rpc_completed`, `sql_batch_completed`, `sp_statement_completed`, and `sql_statement_completed`, a single slow batch or stored procedure call can appear multiple times across batch-level and statement-level completion rows.

## Columns and defaults

| Column | Type | Required | Default and meaning |
| --- | --- | --- | --- |
| EventDateUTC | datetime | Yes | Event UTC timestamp at SQL `datetime` precision; partition key |
| EventName | nvarchar(128) | Yes | Extended Events completion event name (`rpc_completed`, `sql_batch_completed`, `sp_statement_completed`, or `sql_statement_completed`) |
| EventSequence | bigint | Yes | Server `package0.event_sequence` value |
| SessionID | int | No | Session ID that executed the request |
| CPU | bigint | No | CPU time in the source event's native units (microseconds) |
| DurationInMS | numeric(38,3) | No | Event duration converted from microseconds to milliseconds (`duration / 1000.0`) |
| PhysicalReads | bigint | No | Physical reads |
| LogicalReads | bigint | No | Logical reads |
| Writes | bigint | No | Writes |
| RowCount | bigint | No | Rows returned or affected |
| ConnectionResetOption | nvarchar(50) | No | Connection reset option text, when present |
| ObjectName | nvarchar(128) | No | Object name, when present |
| SQLText | nvarchar(max) | No | Statement text, falling back to `batch_text` and then the `sql_text` action |
| ServerPrincipalName | nvarchar(128) | No | Server principal name |
| DatabaseName | nvarchar(128) | No | Context database name |
| ContextInfo | varchar(512) | No | Hex-encoded `CONTEXT_INFO` action value |
| HostName | nvarchar(128) | No | Client host name |
| ApplicationName | nvarchar(128) | No | Client application name |
| EventBody | xml | Yes | Original `<event>` XML element retaining full timestamp precision |

## Constraints and operational limits

- **Primary key and storage**: `PK_z_LongRunningQueryEvent` on `(EventDateUTC, EventName, EventSequence)` with `DATA_COMPRESSION = PAGE` on `PS_SchemaZPartitionGenericDateTime(EventDateUTC)`.
- **Foreign keys**: None.
- **Timestamp precision**: `EventDateUTC` uses SQL `datetime` precision to align with `PS_SchemaZPartitionGenericDateTime`; inspect `EventBody` for the original XE timestamp.
- **Retention**: Collection does not delete older rows; shared `010-Partition` maintenance manages `PS_SchemaZPartitionGenericDateTime` partitions.
- **Baseline deployment**: Creates the table only when absent and preserves existing tables.
