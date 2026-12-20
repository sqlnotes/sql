# z.fn_DigitsOnly

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1010%20Functions/z.fn_DigitsOnly.sql)

## Purpose and behavior

Keeps only ASCII decimal digits (`0` through `9`) from a `varchar(max)` input string, removing all other characters. Use it when extracting raw digits from formatted values such as phone numbers, postal codes, or reference numbers.

This function replaces the former `z.fn_NumbersOnly`, which System post-deployment removes in [DeprecatedObject.sql](../../post/DeprecatedObject.sql). Update any callers referencing `z.fn_NumbersOnly` before deploying.

## Parameters and defaults

| Parameter | Type | Default | Description |
| --- | --- | --- | --- |
| `@str` | `varchar(max)` | Required | Input text from which to extract ASCII digits. |

## Results and side effects

Returns `nvarchar(max)` containing only ASCII digits `0`–`9` from `@str` in their original order.

- Signs (`+`, `-`), decimal separators, spaces, letters, and punctuation are removed.
- `NULL` input returns `NULL`.
- Input with no digits returns an empty string (`N''`).
- No catalog reads or side effects.

## Example

```sql
select z.fn_DigitsOnly('(555) 123-4567 ext. 89');
-- Returns: 555123456789
```

## Dependencies

None. Pure scalar function using built-in `translate`, `replace`, and `replicate`.
