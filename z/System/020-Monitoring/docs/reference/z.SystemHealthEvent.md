# z.SystemHealthEvent

[Monitoring](../readme.md) | [Reference](readme.md) | [Source](../../baseline/2020%20Tables/z.SystemHealthEvent.sql)

## Purpose and behavior

Stores deduplicated events collected from SQL Server's built-in `system_health` Extended Events ring buffer by [z.usp_CollectSystemHealthEvents](z.usp_CollectSystemHealthEvents.md) using [z.fn_ExtractSystemHealthEvent](z.fn_ExtractSystemHealthEvent.md). Query `EventDateUTC` and `EventName` to locate incidents, then inspect `EventBody` for the complete original XML and full-precision timestamp.

## Columns and defaults

| Column | Type | Required | Default and meaning |
| --- | --- | --- | --- |
| EventDateUTC | datetime | Yes | Event UTC timestamp at SQL `datetime` precision; partition key |
| EventName | nvarchar(128) | Yes | `system_health` event name |
| EventHash | uniqueidentifier | Yes | MD5 hash of the original event XML converted to `varbinary(max)` |
| EventBody | xml | Yes | Original `<event>` XML element retaining full timestamp precision |

## Constraints and operational limits

- **Primary key and storage**: `PK_z_SystemHealthEvent` on `(EventDateUTC, EventName, EventHash)` with `DATA_COMPRESSION = PAGE` on `PS_SchemaZPartitionGenericDateTime(EventDateUTC)`.
- **Foreign keys**: None.
- **Concurrency**: The primary key prevents duplicate storage, but `z.usp_CollectSystemHealthEvents` does not serialize concurrent runs; overlapping calls can select the same new key and one insert may fail with a primary-key violation.
- **Retention**: Collection does not delete stored events; shared `010-Partition` maintenance manages `PS_SchemaZPartitionGenericDateTime`.
- **Baseline deployment**: Creates the table only when absent and does not migrate existing tables.
