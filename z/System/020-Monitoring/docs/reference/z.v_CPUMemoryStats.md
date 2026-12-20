# z.v_CPUMemoryStats

[Monitoring](../readme.md) | [Reference](readme.md) | [Source](../../modules/1020%20Views/z.v_CPUMemoryStats.sql)

## Purpose and behavior

Reads recent CPU and memory utilization observations from SQL Server's `RING_BUFFER_SCHEDULER_MONITOR` ring buffer. Because the ring buffer is volatile and holds only recent intervals, call [z.usp_CollectCPUMemoryStats](z.usp_CollectCPUMemoryStats.md) periodically to persist history in [z.CPUMemoryStats](z.CPUMemoryStats.md).

## Columns and defaults

| Column | Type | Meaning |
| --- | --- | --- |
| RecordID | int | Ring-buffer record `@id` attribute |
| Date | datetime | Reconstructed local server observation time (`dateadd(ms, -1 * (ms_ticks - timestamp), getdate())`) |
| SystemIdle | int | System idle CPU percentage |
| SQLProcessUtilization | int | SQL Server process CPU percentage |
| Other | int | Remaining non-SQL CPU percentage (`100 - SystemIdle - SQLProcessUtilization`) |
| UserModeTime | bigint | User-mode CPU time in 100-nanosecond units |
| KernelModeTime | bigint | Kernel-mode CPU time in 100-nanosecond units |
| PageFaults | int | Page fault count |
| WorkingSetDelta | bigint | Working set delta |
| MemoryUtilizationPercentage | int | Memory utilization percentage |

## Constraints and operational limits

- **Permissions**: Requires `VIEW SERVER STATE` on SQL Server 2019, or `VIEW SERVER PERFORMANCE STATE` on SQL Server 2022 and later.
- **Time zone**: `Date` is reconstructed local server time, not UTC.
- **Ring-buffer retention**: Only observations still present in `sys.dm_os_ring_buffers` are visible.

## Example

```sql
select top (30) Date, SQLProcessUtilization, SystemIdle, Other, MemoryUtilizationPercentage
from z.v_CPUMemoryStats
order by Date desc;
```

## Dependencies

`sys.dm_os_ring_buffers`, `sys.dm_os_sys_info`.
