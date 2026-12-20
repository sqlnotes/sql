# z.TraceFilter

[Trace](../readme.md) | [Reference](readme.md) | [Source](../../baseline/2020%20Tables/z.TraceFilter.sql)

## Purpose and behavior

Stores the ordered, typed filter predicates configured for each registered trace before [z.usp_TraceStart](z.usp_TraceStart.md) applies them to SQL Server via `sp_trace_setfilter`.

SQL Server evaluates trace filters per column: predicates on the same `ColumnID` follow their configured `FilterOrdinal` order and `LogicOperator` (`AND`/`OR`), whereas predicates on different columns always combine with `AND`. Native SQL Trace comparison and collation rules apply.

Add filters with [z.usp_TraceAddFilter](z.usp_TraceAddFilter.md) before the first start attempt. Once native filter application begins, changing filters requires closing and recreating the trace.

## Columns and defaults

| Column | Type | Required | Default and meaning |
| --- | --- | --- | --- |
| TraceID | int | Yes | Native SQL Server trace ID matching [z.Trace](z.Trace.md) |
| FilterOrdinal | int | Yes | Sequential 1-based ordinal preserving filter registration order within the trace |
| ColumnID | int | Yes | Filterable SQL Trace column ID (`sys.trace_columns.trace_column_id`) |
| LogicOperator | varchar(3) | Yes | Logical combiner (`AND` or `OR`) applied with other predicates on the same column |
| ComparisonOperator | varchar(8) | Yes | Comparison operator such as `=`, `<>`, `>`, `<`, `>=`, `<=`, `LIKE`, or `NOT LIKE` |
| Value | sql_variant | Yes | Typed filter value converted to match the target trace column's native data type |

## Constraints and operational limits

- **Primary key**: `PK_z_TraceFilter` on `(TraceID, FilterOrdinal)`.
- **No physical foreign keys**: Cleanup on close or abandoned-trace reaping is handled by [z.usp_TraceClose](z.usp_TraceClose.md) and [z.usp_TraceCleanup](z.usp_TraceCleanup.md).
- **Direct DML discouraged**: [z.usp_TraceAddFilter](z.usp_TraceAddFilter.md) validates column filterability, operator names, and `sql_variant` base types required by `sp_trace_setfilter`; direct inserts can cause start-time failures.

## Dependencies

Logically associated with [z.Trace](z.Trace.md). Managed by [z.usp_TraceAddFilter](z.usp_TraceAddFilter.md), [z.usp_TraceStart](z.usp_TraceStart.md), [z.usp_TraceClose](z.usp_TraceClose.md), and [z.usp_TraceCleanup](z.usp_TraceCleanup.md); read by [z.fn_BuildQueryCreateTrace](z.fn_BuildQueryCreateTrace.md).
