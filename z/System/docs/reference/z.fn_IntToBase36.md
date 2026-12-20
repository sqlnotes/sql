# z.fn_IntToBase36

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1010%20Functions/z.fn_IntToBase36.sql)

## Purpose and behavior

Encodes a nonnegative 32-bit integer (`int`) in lowercase base 36 using digits `0`–`9` and letters `a`–`z`. Choose the fixed six-character form (`@IsFixedLength = 1`) when you want lexicographical sorting under a binary collation (such as `Latin1_General_100_BIN2`) to match numeric order.

## Parameters and defaults

| Parameter | Type | Default | Description |
| --- | --- | --- | --- |
| `@Number` | `int` | Required | Nonnegative integer (`0` to `2147483647`) to encode. |
| `@IsFixedLength` | `bit` | Required | `1` to left-pad with zeros to 6 characters; `0` to return the shortest representation. |

## Results and side effects

Returns `varchar(6)`.

- `0` returns `'000000'` when `@IsFixedLength = 1` and `'0'` when `@IsFixedLength = 0`.
- `36` returns `'000010'` when `@IsFixedLength = 1` and `'10'` when `@IsFixedLength = 0`.
- Any negative `@Number`, or `NULL` for either `@Number` or `@IsFixedLength`, returns `NULL`.
- Pure calculation with no catalog reads or side effects.

## Example

```sql
select	z.fn_IntToBase36(36, 0) as Compact,
		z.fn_IntToBase36(36, 1) as FixedLength;
-- Returns: '10' and '000010'
```

## Dependencies

None. Pure scalar function.
