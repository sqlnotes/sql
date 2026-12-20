# z.v_PerformanceCountersDefault

[Monitoring](../readme.md) | [Reference](readme.md) | [Source](../../modules/1030%20Views/z.v_PerformanceCountersDefault.sql)

## Purpose and behavior

Selects the curated subset of live SQL Server performance counters sampled by [z.usp_CollectPerformanceCounters](z.usp_CollectPerformanceCounters.md). It exposes the same seven columns and raw values as [z.v_PerformanceCounters](z.v_PerformanceCounters.md), filtered to key diagnostic categories:

- `SQLServer:Access Methods` (scans, splits, allocations, lock escalations, workfiles/worktables, plus `Worktables From Cache Base`)
- `SQLServer:Availability Replica` and `SQLServer:Availability Group` (`_Total` instance, including base counters)
- `SQLServer:Buffer Manager` and `SQLServer:Buffer Node` (individual nodes retained)
- `SQLServer:Databases` (`_Total` instance)
- `SQLServer:General Statistics`
- `SQLServer:Latches`
- `SQLServer:Locks` (`_Total` instance)
- `SQLServer:Memory Manager`
- `SQLServer:Plan Cache` (`_Total` instance, including `Cache Hit Ratio Base`)
- `SQLServer:SQL Errors` (`Errors/sec` across `_Total`, `DB Offline Errors`, `Info Errors`, `Kill Connection Errors`, and `User Errors`)
- `SQLServer:SQL Statistics`
- `SQLServer:Transactions`

Literal `SQL Server 2022 XTP*` object exclusions are applied.

## Columns and defaults

Identical seven columns to [z.v_PerformanceCounters](z.v_PerformanceCounters.md): `ObjectName`, `CounterName`, `InstanceName`, `CounterValue`, `CounterType`, `CounterTypeName`, and `CounterTypeDescription`.

## Constraints and operational limits

- **Literal object names**: Object and counter names match literally (`SQLServer:...`). Named instances whose performance object prefix differs (for example, `MSSQL$<InstanceName>:...`) or categories absent on the server contribute no rows.
- **No calculation or ordering**: Returns raw DMV readings with no guaranteed row order; apply `ORDER BY` in the consuming query.
- **Permissions**: Inherits `VIEW SERVER STATE` (SQL Server 2019) or `VIEW SERVER PERFORMANCE STATE` (SQL Server 2022+) requirements from [z.v_PerformanceCounters](z.v_PerformanceCounters.md).

## Example

```sql
select ObjectName, CounterName, InstanceName, CounterValue, CounterTypeName
from z.v_PerformanceCountersDefault
order by ObjectName, CounterName, InstanceName;
```

## Dependencies

[z.v_PerformanceCounters](z.v_PerformanceCounters.md).
