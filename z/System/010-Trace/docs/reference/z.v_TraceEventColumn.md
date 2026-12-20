# z.v_TraceEventColumn

[Trace](../readme.md) | [Reference](readme.md) | [Source](../../modules/1020%20Views/z.v_TraceEventColumn.sql)

## Purpose and behavior

Lists every valid combination of SQL Server Trace event class and output column supported by the current instance. Use this view to discover which columns can be captured or filtered for a specific event before calling [z.usp_TraceAddEvents](z.usp_TraceAddEvents.md), [z.usp_TraceAddColumns](z.usp_TraceAddColumns.md), or [z.usp_TraceAddFilter](z.usp_TraceAddFilter.md).

## Columns and defaults

| Column | Type | Required | Default and meaning |
| --- | --- | --- | --- |
| TraceEventID | smallint | Yes | SQL Server Trace event class ID (`sys.trace_events.trace_event_id`) |
| CategoryName | nvarchar(128) | Yes | Event category name (`sys.trace_categories.name`) |
| EventName | nvarchar(128) | Yes | Complete event name (`sys.trace_events.name`) |
| ColumnID | smallint | Yes | SQL Server Trace column ID (`sys.trace_columns.trace_column_id`) |
| ColumnName | nvarchar(128) | Yes | Complete column name (`sys.trace_columns.name`) |
| DataType | nvarchar(128) | Yes | Raw system trace column type (`sys.trace_columns.type_name`) |
| MaxSize | int | No | Maximum column size (`sys.trace_columns.max_size`) |
| IsFilterable | bit | Yes | `1` if the column supports `sp_trace_setfilter` predicates |
| IsRepeatable | bit | Yes | `1` if the column can repeat in an event payload |
| IsRepeatedBase | bit | Yes | `1` if the column is a repeated base column |

## Constraints and operational limits

- **Instance-dependent catalog**: Reflects `sys.trace_event_bindings` on the hosting SQL Server instance.
- **Raw `DataType`**: Unlike [z.v_TraceColumn](z.v_TraceColumn.md), `DataType` in this view exposes the raw `sys.trace_columns.type_name` without mapping `image`/`text` to `varbinary(max)`/`nvarchar(max)`.

## Example

```sql
select EventName, ColumnName, DataType, IsFilterable
from z.v_TraceEventColumn
where EventName = N'SQL:BatchCompleted'
order by ColumnName;
```

## Dependencies

`sys.trace_categories`, `sys.trace_events`, `sys.trace_event_bindings`, `sys.trace_columns`.
