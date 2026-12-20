# z.fn_FormatDurationMilliseconds

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1010%20Functions/z.fn_FormatDurationMilliseconds.sql)

## Purpose and behavior

Formats a signed duration in milliseconds for display as `days hh:mm:ss.fff`, preserving total day counts without wrapping at 24 hours. Use [z.fn_FormatDurationSeconds](z.fn_FormatDurationSeconds.md) when working in whole seconds with a compact output that omits zero days or hours.

The function uses integer and `decimal(20,0)` arithmetic rather than `format()` or `datetime` conversion, so it avoids CLR formatting overhead and handles every `bigint` value—including negative durations and `bigint` minimum (`-9223372036854775808`)—without overflow.

## Parameters and defaults

| Parameter | Type | Default | Description |
| --- | --- | --- | --- |
| `@Milliseconds` | `bigint` | Required | Signed duration in milliseconds. |

## Results and side effects

Returns `varchar(32)` formatted as `[-]<days> hh:mm:ss.fff`.

- `0` returns `'0 00:00:00.000'`.
- `93784567` returns `'1 02:03:04.567'`.
- Negative values keep a leading `-` sign (for example, `-1500` returns `'-0 00:00:01.500'`).
- `NULL` input returns `NULL`.
- Pure calculation with no catalog reads or side effects.

## Example

```sql
select	z.fn_FormatDurationMilliseconds(93784567) as Positive,
		z.fn_FormatDurationMilliseconds(-1500) as Negative;
-- Returns: '1 02:03:04.567' and '-0 00:00:01.500'
```

## Dependencies

None. Pure scalar function.
