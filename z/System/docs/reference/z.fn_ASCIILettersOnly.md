# z.fn_ASCIILettersOnly

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1010%20Functions/z.fn_ASCIILettersOnly.sql)

## Purpose and behavior

Removes every character except English ASCII letters (`A`–`Z` and `a`–`z`) from a `varchar(max)` input string. Use it for lightweight text cleanup where digits, punctuation, spaces, control characters, and non-ASCII characters should all be discarded.

This function replaces the former `z.fn_LettersOnly`, which System post-deployment removes in [DeprecatedObject.sql](../../post/DeprecatedObject.sql). Update any callers referencing `z.fn_LettersOnly` before deploying.

## Parameters and defaults

| Parameter | Type | Default | Description |
| --- | --- | --- | --- |
| `@str` | `varchar(max)` | Required | Input text to strip down to ASCII letters. |

## Results and side effects

Returns `nvarchar(max)` containing only the ASCII letters from `@str`, preserving their original order and case.

- `NULL` input returns `NULL`.
- Input with no ASCII letters returns an empty string (`N''`).
- Non-ASCII letters (such as accented characters or other alphabets) are removed because filtering is performed at the single-byte ASCII level.
- No catalog reads, table writes, or other side effects.

## Example

```sql
select z.fn_ASCIILettersOnly('Order #123 - West (v2)');
-- Returns: OrderWestv
```

## Dependencies

None. Pure scalar function using built-in `translate`, `replace`, and `replicate`.
