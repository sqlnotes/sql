# z.fn_TraceLongRunningQueryByHour

[Monitoring](../readme.md) | [Reference](readme.md) | [Source](../../modules/1030%20Functions/z.fn_TraceLongRunningQueryByHour.sql)

## Purpose and behavior

Summarizes retained long-running-query Trace data by hour and execution-duration range. Use it to compare busy or slow periods within a day. It reads events already stored in `z.TraceLongRunningQuery` and does not start collection.

`@Days` selects the same day-based lookback as the daily summary, using its absolute value. Results group events by their recorded StartTime date and hour. SQLAgent, SSIS, Management Studio, SQLServerCEIP and SQL text containing `backup` are excluded, as are rows with missing application name or SQL text.

## Parameters and defaults

```text
@Days int
```

## Results, permissions, and limits

Returns Date (datetime at the start of each hour, retaining the full calendar date) and counts labelled [1.3-5], [5-10], [10-15], [15-20], [20-25], [25-30], [30-60], [60-90], [90-120], [120-180], [180-240], [240+]. Labels use seconds; first bucket counts any duration below 5 seconds, not a separately enforced 1.3-second lower bound. Read-only. Uses the same day-based lookback as z.fn_TraceLongRunningQueryByDay; hours with no matching rows are omitted. StartTime is not converted to another time zone.

## Dependencies

Direct SQL object dependencies: `z.TraceLongRunningQuery`, `z.fn_GenerateZSequenceID`.

See [architecture and troubleshooting](../architecture.md#operational-limits-and-troubleshooting) for subsystem-wide constraints.
