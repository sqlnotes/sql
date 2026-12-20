# z.fn_FormatDurationSeconds

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1010%20Functions/z.fn_FormatDurationSeconds.sql)

## Purpose and behavior

Formats a duration in seconds as a compact, readable time string whose layout expands to include hours and days only when needed:

- Below 1 hour (`< 3600` seconds): `MM:ss`
- From 1 hour up to 1 day (`3600` to `86399` seconds): `HH:MM:ss`
- 1 day or more (`>= 86400` seconds): `days.HH:MM:ss`

The sign of `@Seconds` is discarded via `abs(@Seconds)`. For signed millisecond durations or to avoid `format()` overhead, use [z.fn_FormatDurationMilliseconds](z.fn_FormatDurationMilliseconds.md).

This function replaces the former `z.fn_SecondsToTimeString`, which System post-deployment removes in [DeprecatedObject.sql](../../post/DeprecatedObject.sql). Update any callers referencing `z.fn_SecondsToTimeString` before deploying.

## Parameters and defaults

| Parameter | Type | Default | Description |
| --- | --- | --- | --- |
| `@Seconds` | `bigint` | Required | Duration in seconds. The absolute value is formatted. |

## Results and side effects

Returns `varchar(30)`.

- `65` returns `'01:05'`.
- `3600` returns `'01:00:00'`.
- `86400` returns `'1.00:00:00'`.
- Negative values format identically to their positive magnitude, except `bigint` minimum (`-9223372036854775808`), where `abs(@Seconds)` raises an arithmetic overflow error.
- `NULL` input returns `NULL`.
- Pure calculation with no catalog reads or side effects.

## Example

```sql
select	z.fn_FormatDurationSeconds(65) as UnderHour,
		z.fn_FormatDurationSeconds(3600) as OneHour,
		z.fn_FormatDurationSeconds(86400) as OneDay;
-- Returns: '01:05', '01:00:00', '1.00:00:00'
```

## Dependencies

None. Uses built-in `format()`.
