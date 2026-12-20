# z.ErrorEvent

[Monitoring](../readme.md) | [Reference](readme.md) | [Source](../../baseline/2020%20Tables/z.ErrorEvent.sql)

## Purpose and behavior

Stores decoded SQL Server error events collected by [z.usp_CollectErrorEvents](z.usp_CollectErrorEvents.md) from the `SchemaZ Error Events` Extended Events session via [z.fn_ExtractErrorEvent](z.fn_ExtractErrorEvent.md). Each row preserves typed error metadata, client/session context, and the original event XML (`EventBody`).

## Columns and defaults

| Column | Type | Required | Default and meaning |
| --- | --- | --- | --- |
| EventDateUTC | datetime | Yes | Event UTC timestamp at SQL `datetime` precision; partition key |
| EventName | nvarchar(128) | Yes | Extended Events event name (`error_reported`) |
| EventSequence | bigint | Yes | Server `package0.event_sequence` value |
| ErrorNumber | int | No | SQL Server error number |
| Severity | int | No | Error severity (session captures severity `> 10`) |
| State | int | No | Error state |
| IsUserDefined | bit | No | Whether the error is user-defined |
| ErrorCategory | int | No | Numeric error category code |
| ErrorCategoryText | nvarchar(100) | No | Error category map text |
| ErrorDestination | int | No | Numeric error destination code |
| ErrorDestinationText | nvarchar(100) | No | Error destination map text |
| IsIntercepted | bit | No | Whether the error was intercepted (for example, by `TRY...CATCH`) |
| ErrorMessage | nvarchar(max) | No | Error message text |
| SQLText | nvarchar(max) | No | Captured `sql_text` action payload |
| SessionServerPrincipalName | nvarchar(128) | No | Session server principal name |
| ServerInstanceName | nvarchar(128) | No | SQL Server instance name |
| DatabaseName | nvarchar(128) | No | Database name where the error occurred |
| ContextInfo | varchar(512) | No | Hex-encoded `CONTEXT_INFO` action value |
| HostName | nvarchar(128) | No | Client host name |
| ApplicationName | nvarchar(128) | No | Client application name |
| EventBody | xml | Yes | Original `<event>` XML element retaining full timestamp precision |

## Constraints and operational limits

- **Primary key and storage**: `PK_z_ErrorEvent` on `(EventDateUTC, EventName, EventSequence)` with `DATA_COMPRESSION = PAGE` on `PS_SchemaZPartitionGenericDateTime(EventDateUTC)`.
- **Foreign keys**: None.
- **Timestamp precision**: `EventDateUTC` uses SQL `datetime` precision to align with `PS_SchemaZPartitionGenericDateTime`; inspect `EventBody` for the original sub-millisecond XE timestamp.
- **Retention**: Collection does not delete older rows; shared `010-Partition` maintenance manages `PS_SchemaZPartitionGenericDateTime` partitions.
- **Baseline deployment**: Creates the table only when absent and preserves existing tables.
