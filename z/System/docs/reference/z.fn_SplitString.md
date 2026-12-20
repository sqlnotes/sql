# z.fn_SplitString

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1010%20Functions/z.fn_SplitString.sql)

## Purpose and behavior

Splits delimited text into numbered rows using a single- or multi-character separator. Unlike SQL Server's built-in `string_split`, which accepts only a one-character delimiter, `z.fn_SplitString` accepts any `nvarchar(100)` separator and preserves trailing spaces in both `@Str` and `@Separator`.

## Parameters and defaults

| Parameter | Type | Default | Description |
| --- | --- | --- | --- |
| `@Str` | `nvarchar(max)` | Required | Input text to split. |
| `@Separator` | `nvarchar(100)` | Required | Delimiter string (1 to 100 characters). |

## Results and side effects

Inline table-valued function returning one row per token:

| Column | Type | Description |
| --- | --- | --- |
| `Ordinal` | `int` | 1-based token position. |
| `Value` | `nvarchar(max)` | Token text between separators (empty tokens between consecutive separators or after a trailing separator are preserved). |

- `NULL` or empty `@Str`, or `NULL` or empty `@Separator`, returns zero rows.
- Pure calculation with no catalog reads or side effects.

## Transactions, permissions, and limits

- Select with `order by Ordinal` when output order matters.
- Implemented with a recursive CTE; inputs with more than 100 tokens require `option (maxrecursion 0)` on the calling query.

## Example

```sql
select Ordinal, Value
from z.fn_SplitString(N'alpha::beta::gamma', N'::')
order by Ordinal
option (maxrecursion 0);
```

## Dependencies

None. Pure inline table-valued function.
