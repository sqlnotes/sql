# z.fn_FormatSqlVariantLiteral

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1010%20Functions/z.fn_FormatSqlVariantLiteral.sql)

## Purpose and behavior

Formats any `sql_variant` value into a lossless, type-preserving T-SQL literal expression (for example, `convert(datetime2(3), '...', 126)`, `cast(42 as bigint)`, or `N'text'`). Used by partition boundary and extended-property scripting procedures such as [z.usp_CopyExtendedProperty](z.usp_CopyExtendedProperty.md) to emit executable DDL that reconstructs the exact original base type, precision, scale, and length.

Supported `sql_variant` base types include exact and approximate numerics (`bit`, `tinyint`, `smallint`, `int`, `bigint`, `decimal`, `numeric`, `money`, `smallmoney`, `float`, `real`), date and time types (`date`, `datetime`, `smalldatetime`, `datetime2`, `datetimeoffset`, `time`), `uniqueidentifier`, binary types (`binary`, `varbinary`), and character strings (`nvarchar`, `nchar`, `varchar`, `char`). Single quotes inside string values are escaped by doubling them.

## Parameters and defaults

| Parameter | Type | Default | Description |
| --- | --- | --- | --- |
| `@Value` | `sql_variant` | Required | Variant value to format as a T-SQL literal expression. |

## Results and side effects

Returns `nvarchar(max)` containing a T-SQL expression that evaluates to the original value and type, or `N'null'` when `@Value` is `NULL`.

- No catalog reads or side effects.
- When passing the formatted expression to a stored procedure parameter typed as `sql_variant` (such as `sys.sp_addextendedproperty`), assign the expression to a `sql_variant` variable first (`declare @v sql_variant = <expr>; exec sys.sp_addextendedproperty ..., @value = @v;`) because T-SQL `EXEC` arguments do not accept inline `cast(...)` or `convert(...)` expressions.

## Example

```sql
select	z.fn_FormatSqlVariantLiteral(cast(42 as bigint)) as BigIntLiteral,
		z.fn_FormatSqlVariantLiteral(cast('2026-01-15T12:30:00.123' as datetime2(3))) as DateTime2Literal,
		z.fn_FormatSqlVariantLiteral(N'O''Brien') as StringLiteral,
		z.fn_FormatSqlVariantLiteral(null) as NullLiteral;
```

## Dependencies

None. Uses built-in `sql_variant_property`, `cast`, `convert`, and `replace`.
