# z.v_PerformanceCounters

[Monitoring](../readme.md) | [Reference](readme.md) | [Source](../../modules/1030%20Views/z.v_PerformanceCounters.sql)

## Purpose and behavior

Returns live raw SQL Server performance counters from `sys.dm_os_performance_counters` left-joined to [z.v_PerformanceCounterTypes](z.v_PerformanceCounterTypes.md) so each row includes its counter-type name and interpretation guidance.

This view does not sample, persist, or compute rates or averages. Use [z.v_PerformanceCountersDefault](z.v_PerformanceCountersDefault.md) for the curated collector subset, and [z.usp_CollectPerformanceCounters](z.usp_CollectPerformanceCounters.md) to sample and calculate historical rates and averages into [z.PerformanceCounters](z.PerformanceCounters.md).

## Columns and defaults

| Column | Type | Meaning |
| --- | --- | --- |
| ObjectName | nchar(128) | Performance object name (`sys.dm_os_performance_counters.object_name`) |
| CounterName | nchar(128) | Performance counter name (`counter_name`) |
| InstanceName | nchar(128) | Performance counter instance name (`instance_name`) |
| CounterValue | bigint | Raw `cntr_value` reading |
| CounterType | int | Raw `cntr_type` code |
| CounterTypeName | nvarchar(64) | Windows counter-type constant name from `z.v_PerformanceCounterTypes` (`NULL` if unrecognized) |
| CounterTypeDescription | nvarchar(512) | Interpretation guidance from `z.v_PerformanceCounterTypes` (`NULL` if unrecognized) |

## Constraints and operational limits

- **Permissions**: Requires `VIEW SERVER STATE` on SQL Server 2019, or `VIEW SERVER PERFORMANCE STATE` on SQL Server 2022 and later.
- **Unrecognized types**: Left join preserves any counter whose `cntr_type` is absent from `z.v_PerformanceCounterTypes` with `NULL` lookup fields.
- **Fixed-width names**: Preserves SQL Server's native `nchar(128)` name columns from `sys.dm_os_performance_counters`.

## Example

```sql
select ObjectName, CounterName, InstanceName, CounterValue, CounterType, CounterTypeName, CounterTypeDescription
from z.v_PerformanceCounters
where ObjectName like N'%Buffer Manager%';
```

## Dependencies

`sys.dm_os_performance_counters`, [z.v_PerformanceCounterTypes](z.v_PerformanceCounterTypes.md).
