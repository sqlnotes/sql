# z.usp_GetQueryResultToSQL

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_GetQueryResultToSQL.sql)

## Purpose and behavior

Executes a supplied T-SQL query and converts its first result set into a standalone `SELECT ... FROM (VALUES ...) v(...)` statement that reproduces the exact column names, types, and row values. Use it when preparing sample data, reference-data scripts, or tests that need a fixed inline result set.

The procedure inspects the query's result shape using `sys.sp_describe_first_result_set`, creates a temporary table matching the described columns (converting `timestamp`/`rowversion` columns to `binary(8)`), executes `@Query` into that table, formats each row as SQL literals, and returns the generated `SELECT` statement through `@SQL`.

If `@Query` returns zero rows, the procedure emits a `SELECT TOP 0 ... FROM (VALUES (...)) v(...)` statement that preserves the column names and types without returning rows.

## Parameters and defaults

```text
@Query nvarchar(max)
@SQL nvarchar(max) output
```

- `@Query`: Trusted T-SQL query whose first result set is described and executed.
- `@SQL`: Output parameter populated with the generated `SELECT ... FROM (VALUES ...) v(...)` SQL text.

## Results and side effects

No result set. Populates `@SQL output` with the generated query text. Because `@Query` is executed dynamically, any side effects of `@Query` take effect in the current session.

## Transactions, permissions, and limits

- **Transactions**: Sets `nocount on` and opens no internal transaction.
- **Trusted input**: `@Query` is executed dynamically with `exec(@Query)`; supply only trusted SQL.
- **Date/time precision**: Date and time types (`date`, `time`, `datetime2`, `datetimeoffset`, `smalldatetime`, `datetime`) are formatted using style `120` (second precision); fractional seconds and time-zone offsets are truncated.
- **Metadata restriction**: Because the procedure relies on `sys.sp_describe_first_result_set` and `INSERT ... EXEC`, `@Query` must be describable by `sp_describe_first_result_set` (for example, queries depending on local temporary tables or dynamic result shapes can fail) and cannot be called inside another `INSERT ... EXEC`.
- **Permissions**: The caller's normal permissions apply to executing `@Query` and calling `sys.sp_describe_first_result_set`.

## Example

```sql
declare @SQL nvarchar(max);

exec z.usp_GetQueryResultToSQL
	@Query = N'select top (5) object_id, name from sys.tables order by object_id',
	@SQL = @SQL output;

exec z.usp_PrintString @Str = @SQL;
```

## Dependencies

`sys.sp_describe_first_result_set`, `sys.sp_executesql`.
