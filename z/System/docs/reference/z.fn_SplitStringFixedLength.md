# z.fn_SplitStringFixedLength

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1010%20Functions/z.fn_SplitStringFixedLength.sql)

## Purpose and behavior

Breaks a string into sequential fixed-length chunks of `@Length` characters, with the final chunk containing any remaining characters. Use it when sending long text to an output facility with a per-call size limit, such as `PRINT` (see [z.usp_PrintString](z.usp_PrintString.md)). Trailing spaces in `@Str` are preserved.

## Parameters and defaults

| Parameter | Type | Default | Description |
| --- | --- | --- | --- |
| `@Str` | `nvarchar(max)` | Required | Input text to divide into chunks. |
| `@Length` | `int` | Required | Positive maximum character length per chunk. |

## Results and side effects

Inline table-valued function returning one row per chunk:

| Column | Type | Description |
| --- | --- | --- |
| `Ordinal` | `int` | 1-based chunk index. |
| `Value` | `nvarchar(max)` | Chunk text of up to `@Length` characters. |

- `NULL` or empty `@Str`, or `@Length <= 0` or `NULL`, returns zero rows.
- Pure calculation with no catalog reads or side effects.

## Transactions, permissions, and limits

- Select with `order by Ordinal` when chunk order matters.
- Implemented with a recursive CTE; inputs producing more than 100 chunks require `option (maxrecursion 0)` on the calling query.

## Example

```sql
select Ordinal, Value
from z.fn_SplitStringFixedLength(N'ABCDEFGHIJ', 4)
order by Ordinal
option (maxrecursion 0);
-- Returns: (1, 'ABCD'), (2, 'EFGH'), (3, 'IJ')
```

## Dependencies

None. Pure inline table-valued function.
