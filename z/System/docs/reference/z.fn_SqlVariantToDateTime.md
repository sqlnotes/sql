# z.fn_SqlVariantToDateTime

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1010%20Functions/z.fn_SqlVariantToDateTime.sql)

## Purpose and behavior

Interprets a `sql_variant` value as a `datetime` and reports its original SQL Server base type. Used by partition metadata views such as [z.v_PartitionedIndexes](z.v_PartitionedIndexes.md) to normalize partition boundary values into dates.

- When the base type is `bigint`, the value is decoded as a Schema Z sequence identifier (extracting elapsed seconds since `1900-01-01` via `@value / 268435456`, matching [z.fn_ZSequenceIDToDatetime](z.fn_ZSequenceIDToDatetime.md)).
- When the base type is `uniqueidentifier`, `Value` is returned as `NULL`.
- For all other base types, the value is converted with `try_cast(... as datetime)`.

## Parameters and defaults

| Parameter | Type | Default | Description |
| --- | --- | --- | --- |
| `@value` | `sql_variant` | Required | Variant value to interpret as a `datetime`. |

## Results and side effects

Inline table-valued function returning one row:

| Column | Type | Description |
| --- | --- | --- |
| `BaseDataType` | `varchar(128)` | Underlying SQL Server base type reported by `sql_variant_property`, or `NULL` when `@value` is `NULL`. |
| `Value` | `datetime` | Converted or decoded `datetime`, or `NULL` when conversion is not applicable or fails. |

- No catalog reads or side effects.

## Transactions, permissions, and limits

- For `bigint` inputs outside the representable `datetime` range (`1753-01-01` through `9999-12-31`), intermediate `dateadd` arithmetic can raise an arithmetic overflow error before `try_cast` runs.

## Example

```sql
select BaseDataType, Value
from z.fn_SqlVariantToDateTime(cast('2026-01-15' as date));
-- Returns: BaseDataType = 'date', Value = 2026-01-15 00:00:00.000
```

## Dependencies

None. Uses built-in `sql_variant_property`, `dateadd`, and `try_cast`. Related helpers: [z.fn_GenerateZSequenceID](z.fn_GenerateZSequenceID.md), [z.fn_ZSequenceIDToDatetime](z.fn_ZSequenceIDToDatetime.md), and [z.v_PartitionedIndexes](z.v_PartitionedIndexes.md).
