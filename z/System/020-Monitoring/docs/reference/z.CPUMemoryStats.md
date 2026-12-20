# z.CPUMemoryStats

[Monitoring](../readme.md) | [Reference](readme.md) | [Source](../../baseline/2020%20Tables/z.CPUMemoryStats.sql)

## Purpose and behavior

Stores SQL Server CPU and memory utilization history collected by [z.usp_CollectCPUMemoryStats](z.usp_CollectCPUMemoryStats.md) from [z.v_CPUMemoryStats](z.v_CPUMemoryStats.md), keeping at most one row per local server second.

When collecting, `z.usp_CollectCPUMemoryStats` truncates `Date` down to whole seconds, picks the latest source reading within each second, updates matching rows, and inserts unseen seconds. `RecordID` and `SQLServerStartTime` are not stored.

## Columns and defaults

| Column | Type | Required | Default and meaning |
| --- | --- | --- | --- |
| Date | datetime | Yes | Reconstructed local server observation timestamp (truncated to whole seconds by the collector) |
| SystemIdle | int | No | System idle CPU percentage |
| SQLProcessUtilization | int | No | SQL Server process CPU percentage |
| Other | int | No | Remaining non-SQL CPU percentage (`100 - SystemIdle - SQLProcessUtilization`) |
| UserModeTime | bigint | No | User-mode CPU time in 100-nanosecond units |
| KernelModeTime | bigint | No | Kernel-mode CPU time in 100-nanosecond units |
| PageFaults | int | No | Page fault count |
| WorkingSetDelta | bigint | No | Working set delta (widened to `bigint` to preserve values above `int` range) |
| MemoryUtilizationPercentage | int | No | Memory utilization percentage |

## Constraints and operational limits

- **Primary key and storage**: `PK_z_CPUMemoryStats` on `(Date)` with `DATA_COMPRESSION = PAGE` on `PS_SchemaZPartitionGenericDateTime(Date)`.
- **Foreign keys**: None.
- **Whole-second convention**: No `CHECK` constraint enforces whole seconds on `Date`; direct writes may insert fractional seconds.
- **Time zone**: `Date` stores local server time, not UTC.
- **Baseline deployment**: Creates the table when absent, or widens an existing `int` `WorkingSetDelta` column to nullable `bigint` without replacing rows.
- **Scope**: Stores history for the local SQL Server instance only, not a multi-server repository.
