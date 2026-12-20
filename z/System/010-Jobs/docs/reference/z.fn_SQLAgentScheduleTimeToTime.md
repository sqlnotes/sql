# z.fn_SQLAgentScheduleTimeToTime

[Jobs](../readme.md) | [Reference](readme.md) | [Source](../../modules/1010%20Functions/z.fn_SQLAgentScheduleTimeToTime.sql)

## Purpose and behavior

Converts a SQL Server Agent integer schedule time (`HHMMSS`, such as `93000` or `235959`) into a SQL `time(0)` value (such as `09:30:00` or `23:59:59`).

Left-pads the integer with zeroes to six digits, splits into `HH:MM:SS`, and converts to `time(0)`. Used by [z.fn_FromSQLAgentSchedule](z.fn_FromSQLAgentSchedule.md) when formatting native `msdb.dbo.sysschedules` start and end times into readable text.

## Parameters and defaults

```text
@Time int
```

- `@Time`: SQL Agent integer time in `HHMMSS` form (`0` through `235959`).

## Results and side effects

Returns `time(0)` (scalar). No writes or side effects.

- Returns `NULL` when `@Time` is `NULL`.
- Raises a SQL Server conversion error if `@Time` does not represent a valid wall-clock time (for example, `250000` or negative values).

## Transactions, permissions, and limits

- Read-only scalar function with no external dependencies.

## Example

```sql
select z.fn_SQLAgentScheduleTimeToTime(93000) StartTime; -- 09:30:00
```

## Dependencies

Built-in string and conversion functions only.
