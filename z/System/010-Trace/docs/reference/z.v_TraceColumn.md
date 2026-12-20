# z.v_TraceColumn

[Trace](../readme.md) | [Reference](readme.md) | [Source](../../modules/1020%20Views/z.v_TraceColumn.sql)

## Purpose and behavior

Lists all SQL Server Trace columns available on the current instance along with their mapped table-column definitions and filtering capabilities. Use `ColumnName` values from this view when passing `@EventColumnList` to [z.usp_TraceAddEvents](z.usp_TraceAddEvents.md), `@ColumnList` to [z.usp_TraceAddColumns](z.usp_TraceAddColumns.md) or [z.usp_TraceRemoveColumns](z.usp_TraceRemoveColumns.md), and `@ColumnName` to [z.usp_TraceAddFilter](z.usp_TraceAddFilter.md).

Legacy `image` and `text` system trace types are mapped to modern `varbinary(max)` and `nvarchar(max)` definitions for receiving-table creation.

## Columns and defaults

| Column | Type | Required | Default and meaning |
| --- | --- | --- | --- |
| ColumnID | smallint | Yes | SQL Server Trace column ID (`sys.trace_columns.trace_column_id`) |
| ColumnName | nvarchar(128) | Yes | Complete trace column name used in Trace procedure parameters |
| SystemDataType | nvarchar(128) | Yes | Raw data type name reported by `sys.trace_columns.type_name` |
| DataType | nvarchar(128) | Yes | Normalized base type (`image` mapped to `varbinary`, `text` mapped to `nvarchar`; other types unchanged) |
| MaxSize | int | No | Maximum size reported by `sys.trace_columns.max_size` |
| Definition | nvarchar(151) | Yes | SQL column type definition used for receiving tables (`varbinary(max)`, `nvarchar(max)`, `nvarchar(<MaxSize>)`, or `type_name`) |
| IsFilterable | bit | Yes | `1` if the column supports `sp_trace_setfilter` predicates |
| IsRepeatable | bit | Yes | `1` if the column can repeat in an event payload |
| IsRepeatedBase | bit | Yes | `1` if the column is a repeated base column |

## Constraints and operational limits

- **Instance-dependent catalog**: Column set and sizes come directly from `sys.trace_columns` on the hosting SQL Server instance.
- **Event compatibility**: Not every column applies to every event; query [z.v_TraceEventColumn](z.v_TraceEventColumn.md) to verify which columns a specific event supports.

## Example

```sql
select ColumnID, ColumnName, Definition, IsFilterable
from z.v_TraceColumn
where IsFilterable = 1
order by ColumnName;
```

## Dependencies

`sys.trace_columns`.
