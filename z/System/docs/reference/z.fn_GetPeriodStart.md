# z.fn_GetPeriodStart

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1010%20Functions/z.fn_GetPeriodStart.sql)

## Purpose and behavior

Calculates the start of the anchored time interval containing `@Date`. Use it to bucket timestamps into fixed intervals such as 5 minutes, 1 week, or 3 months, optionally aligned to a custom starting date and time.

- Supported `@Period` values are `'Second'`, `'Minute'`, `'Hourly'`, `'Daily'`, `'Weekly'`, `'Monthly'`, and `'Yearly'`.
- Negative `@Interval` values use their absolute width (`abs(@Interval)`).
- Non-weekly periods default `@StartDate` to `2020-01-01 00:00:00`. Passing `@StartDate` preserves that anchor's alignment, including time-of-day.
- `Monthly` and `Yearly` boundaries preserve the original anchor day of month, clipping to the last day of shorter months when needed.
- `Weekly` boundaries always start at Monday midnight (`00:00:00`) independently of `DATEFIRST`, anchored to the Monday of `@StartDate`'s week (or `1900-01-01` when `@StartDate` is `NULL`).

## Parameters and defaults

| Parameter | Type | Default | Description |
| --- | --- | --- | --- |
| `@Date` | `datetime` | Required | Timestamp to bucket. |
| `@Period` | `varchar(20)` | Required | Interval unit: `'Second'`, `'Minute'`, `'Hourly'`, `'Daily'`, `'Weekly'`, `'Monthly'`, or `'Yearly'`. |
| `@Interval` | `int` | Required | Number of period units per bucket. Negative values use their absolute width; `0` returns `NULL`. |
| `@StartDate` | `datetime2` | `null` | Optional anchor timestamp. Defaults to `2020-01-01` (or `1900-01-01` for `'Weekly'`). |

## Results and side effects

Returns `datetime` representing the latest anchored boundary at or before `@Date`.

- Returns `NULL` when `@Date` is `NULL`, `@Period` is `NULL` or unrecognized, or `@Interval` is `0` or `NULL`.
- Works symmetrically for dates both before and after `@StartDate`.
- Pure calculation with no catalog reads or side effects.

## Transactions, permissions, and limits

- The computed boundary must fit within SQL Server `datetime` range (`1753-01-01` through `9999-12-31`).
- SQL Server 2019 and 2022 require the final `dateadd` offset to fit an `int`, which limits `'Second'` offsets to about 68 years from the anchor.

## Example

```sql
select	z.fn_GetPeriodStart('2026-01-15 14:23:45', 'Minute', 15, default) as QuarterHour,
		z.fn_GetPeriodStart('2026-01-15 14:23:45', 'Weekly', 1, default) as WeekStart,
		z.fn_GetPeriodStart('2026-03-31 10:00:00', 'Monthly', 3, '2026-01-01') as QuarterStart;
```

## Dependencies

None. Pure scalar function.
