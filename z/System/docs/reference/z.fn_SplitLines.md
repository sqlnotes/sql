# z.fn_SplitLines

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1010%20Functions/z.fn_SplitLines.sql)

## Purpose and behavior

Splits multiline text into numbered rows using CR (`char(13)`), LF (`char(10)`), and CRLF (`char(13) + char(10)`) line endings. Use `Ordinal` to preserve original line order and `Value` for each line's text.

- Empty lines and trailing spaces are preserved, including an empty final row when the input ends with a line separator.
- Adjacent LF followed by CR (`LF` + `CR`) is treated as two separate line breaks, producing an empty line between them.
- Supplementary Unicode characters are supported under `_SC` collations.

This function replaces the former `z.fn_ReadLinesFromString`, which System post-deployment removes in [DeprecatedObject.sql](../../post/DeprecatedObject.sql). Update any callers referencing `z.fn_ReadLinesFromString` before deploying.

## Parameters and defaults

| Parameter | Type | Default | Description |
| --- | --- | --- | --- |
| `@Str` | `nvarchar(max)` | Required | Multiline text to split. |

## Results and side effects

Inline table-valued function returning one row per line:

| Column | Type | Description |
| --- | --- | --- |
| `Ordinal` | `int` | 1-based line number. |
| `Value` | `nvarchar(max)` | Text of the line with its line terminator removed. |

- `NULL` or empty string (`N''`) returns zero rows.
- Pure calculation with no catalog reads or side effects.

## Transactions, permissions, and limits

- Always add `order by Ordinal` when line order matters.
- Implemented with a recursive CTE; for inputs containing more than 100 lines, add `option (maxrecursion 0)` to the calling query.

## Example

```sql
declare @Text nvarchar(max) = N'First line' + char(13) + char(10) + N'Second line' + char(10) + N'Third line';

select Ordinal, Value
from z.fn_SplitLines(@Text)
order by Ordinal
option (maxrecursion 0);
```

## Dependencies

None. Pure inline table-valued function.
