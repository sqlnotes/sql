# z.v_PerformanceCounterTypes

[Monitoring](../readme.md) | [Reference](readme.md) | [Source](../../modules/1020%20Views/z.v_PerformanceCounterTypes.sql)

## Purpose and behavior

Provides a static lookup describing the six `cntr_type` codes exposed by `sys.dm_os_performance_counters`. Join `CounterType` to `cntr_type` (or query [z.v_PerformanceCounters](z.v_PerformanceCounters.md)) to determine whether a raw performance counter value is a point-in-time gauge, cumulative rate counter, fraction numerator, interval average, or base denominator.

## Columns and defaults

| Column | Type | Meaning |
| --- | --- | --- |
| CounterType | int | Numeric `cntr_type` code (`65792`, `272696320`, `272696576`, `537003264`, `1073874176`, `1073939712`) |
| CounterTypeName | nvarchar(64) | Windows performance counter type constant (`PERF_COUNTER_LARGE_RAWCOUNT`, `PERF_COUNTER_COUNTER`, `PERF_COUNTER_BULK_COUNT`, `PERF_LARGE_RAW_FRACTION`, `PERF_AVERAGE_BULK`, `PERF_LARGE_RAW_BASE`) |
| Description | nvarchar(512) | Formula and interpretation summary for the counter type |

## Constraints and operational limits

- **No DMV dependencies**: Pure constant `VALUES` view; requires only `SELECT` permission on the view.
- **Descriptive only**: Does not sample counters, compute rates, or pair base counters. When calculating fractions or averages, match the base counter by object, instance, and base name, guard against zero denominators, and start a fresh interval after counter resets or server restarts.
- **Scope**: Covers SQL Server's six documented DMV counter types rather than all Windows performance-counter constants. Use a `LEFT JOIN` when enriching DMV rows so any unrecognized type remains visible.

References: [SQL Server DMV counter semantics](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-views/sys-dm-os-performance-counters-transact-sql), [counter algorithms](https://learn.microsoft.com/en-us/windows/win32/wmisdk/counter-algorithm-counter-types), [base counter types](https://learn.microsoft.com/en-us/windows/win32/wmisdk/base-counter-types), and [.NET PerformanceData CounterType](https://learn.microsoft.com/en-us/dotnet/api/system.diagnostics.performancedata.countertype).

## Example

```sql
select CounterType, CounterTypeName, Description
from z.v_PerformanceCounterTypes
order by CounterType;
```

## Dependencies

None.
