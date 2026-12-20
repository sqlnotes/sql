# z.PerformanceCounters

[Monitoring](../readme.md) | [Reference](readme.md) | [Source](../../baseline/2020%20Tables/z.PerformanceCounters.sql)

## Purpose and behavior

Stores sampled and calculated SQL Server performance-counter measurements persisted by [z.usp_CollectPerformanceCounters](z.usp_CollectPerformanceCounters.md) from [z.v_PerformanceCountersDefault](z.v_PerformanceCountersDefault.md). Each row captures the UTC sample timestamp, counter identity, raw value, optional matching base value, actual elapsed seconds since the prior sample, and calculated `CounterValue`.

For calculation rules across the six SQL Server counter types (gauges, per-second rates, raw fractions, interval averages, and bases), see [z.usp_CollectPerformanceCounters](z.usp_CollectPerformanceCounters.md) and [z.v_PerformanceCounterTypes](z.v_PerformanceCounterTypes.md).

## Columns and defaults

| Column | Type | Required | Default and meaning |
| --- | --- | --- | --- |
| Date | datetime | Yes | UTC sample timestamp; partition key |
| ObjectName | nvarchar(128) | Yes | SQL Server performance object name |
| CounterName | nvarchar(128) | Yes | Performance counter name |
| InstanceName | nvarchar(128) | Yes | Performance counter instance name (empty string when none) |
| CounterType | int | Yes | Native `cntr_type` code from `sys.dm_os_performance_counters` |
| CounterValue | float | No | Calculated value (latest gauge, per-second rate, percentage, or per-operation average); `NULL` when calculation is unavailable (missing/ambiguous base, zero denominator, counter decrease, or missing prior sample) |
| RawValue | bigint | Yes | Latest raw `cntr_value` reading |
| BaseValue | bigint | No | Latest matching base counter reading, when applicable |
| ElapsedSeconds | float | Yes | Actual elapsed seconds between the previous and current sample |

## Constraints and operational limits

- **Primary key and storage**: `PK_z_PerformanceCounters` on `(Date, ObjectName, CounterName, InstanceName)` with `DATA_COMPRESSION = PAGE` on `PS_SchemaZPartitionGenericDateTime(Date)`.
- **Foreign keys**: None.
- **Concurrent collectors**: Concurrent collector runs can contribute distinct sample timestamps; identical `(Date, ObjectName, CounterName, InstanceName)` keys refresh the existing row.
- **Retention**: Sampling does not perform partition maintenance or alter retention policies; shared `010-Partition` maintenance manages `PS_SchemaZPartitionGenericDateTime`.
- **Baseline deployment**: Creates the table only when absent while preserving existing rows.
