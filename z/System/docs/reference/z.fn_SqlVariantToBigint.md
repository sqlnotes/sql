# z.fn_SqlVariantToBigint

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1010%20Functions/z.fn_SqlVariantToBigint.sql)

## Purpose and behavior

Safely converts a `sql_variant` value to `bigint` when its underlying base type is numeric, a character string, or a binary value of at most 8 bytes. Designed for metadata or synchronization code that inspects mixed-type `sql_variant` values without risking runtime conversion errors.

Eligible `sql_variant` base types:

- Numeric: `bigint`, `int`, `smallint`, `tinyint`, `bit`, `decimal`, `numeric`, `money`, `smallmoney`, `float`, `real`
- Character string: `varchar`, `nvarchar`, `char`, `nchar`
- Binary: `binary`, `varbinary` with `datalength(@Value) <= 8` (for example, `rowversion`)

## Parameters and defaults

| Parameter | Type | Default | Description |
| --- | --- | --- | --- |
| `@Value` | `sql_variant` | Required | Variant value to convert to `bigint`. |

## Results and side effects

Returns `bigint` from `try_cast(@Value as bigint)` for eligible inputs, or `NULL` without raising an error for:

- `NULL` input
- Date and time types (`date`, `datetime`, `datetime2`, `datetimeoffset`, `smalldatetime`, `time`)
- `uniqueidentifier`
- Binary values longer than 8 bytes (such as 10-byte CDC LSNs)
- Non-numeric or out-of-range character strings and numeric values that cannot be cast to `bigint`

No catalog reads or side effects.

## Example

```sql
select	z.fn_SqlVariantToBigint(cast(0x00000000000007D0 as binary(8))) as RowVerAsBigint,
		z.fn_SqlVariantToBigint(N'12345') as StringAsBigint,
		z.fn_SqlVariantToBigint(cast(getdate() as sql_variant)) as DateReturnsNull;
-- Returns: 2000, 12345, NULL
```

## Dependencies

None. Uses built-in `sql_variant_property`, `datalength`, and `try_cast`.
