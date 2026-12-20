# Monitoring usage

[Monitoring](readme.md) · [Architecture and troubleshooting](architecture.md) · [Object reference](reference/readme.md)

Use live views for immediate checks and call the collectors on demand or from scheduled jobs when you need retained history. Installation does not start collection, create Extended Events sessions, or schedule jobs automatically.

## Live active requests and space inspection

Query live views to inspect current requests, blocking chains, and database storage, then persist a point-in-time request snapshot or `system_health` slice when needed:

```sql
-- Active requests and blocking (use z.v_ActiveSessionsNoPlan to skip XML plan extraction)
select SessionID, BlockerSessionID, DurationInSecond, WaitType, DatabaseName, SQLText, BlockerQuery
from z.v_ActiveSessions
order by DurationInSecond desc;

-- Per-index partition and per-object space in the current database
select top (20) SchemaName, ObjectName, IndexName, PartitionNumber, [RowCount], UsedSpaceKB, ReservedSpaceKB, FreeSpaceKB
from z.v_IndexSpaceUsed
order by ReservedSpaceKB desc;

select top (20) SchemaName, TableName, [RowCount], ReservedKB, DataKB, IndexSize, Unused
from z.v_ObjectSpaceUsed
order by ReservedKB desc;

-- Persist a snapshot of active requests and collect system_health events
exec z.usp_TakeSnapshotActiveSessions;
exec z.usp_CollectSystemHealthEvents;
```

- Snapshots capture requests visible at collection time (excluding `@@SPID`), not a full session history. Restrict access to stored SQL text, query plans, and client details.
- For index space, use page counts or `*KB` columns (`8 KB` per page) for exact calculations; the compatibility `*MB` columns retain the original `8.192 / 1024` conversion.

## CPU and memory history

Persist recent readings from SQL Server's scheduler-monitor ring buffer (`z.v_CPUMemoryStats`) into `z.CPUMemoryStats`:

```sql
exec z.usp_CollectCPUMemoryStats;

select top (60) Date, SQLProcessUtilization, SystemIdle, Other, MemoryUtilizationPercentage
from z.CPUMemoryStats
order by Date desc;
```

`z.usp_CollectCPUMemoryStats` truncates `Date` down to whole local seconds, refreshes each existing second with the latest available source reading, and inserts unseen seconds. See [z.usp_CollectCPUMemoryStats](reference/z.usp_CollectCPUMemoryStats.md) for transaction locking, permissions, and ring-buffer limits.

## Performance counter history and counter types

Inspect live counters and counter-type semantics before sampling:

```sql
select CounterType, CounterTypeName, Description
from z.v_PerformanceCounterTypes
order by CounterType;

select ObjectName, CounterName, InstanceName, CounterValue, CounterTypeName
from z.v_PerformanceCountersDefault
order by ObjectName, CounterName, InstanceName;

select ObjectName, CounterName, InstanceName, CounterValue, CounterType, CounterTypeName, CounterTypeDescription
from z.v_PerformanceCounters
where ObjectName like N'%Buffer Manager%';
```

Collect a bounded window of calculated performance counters into `z.PerformanceCounters` (always pass `@Duration` explicitly for a bounded run, since the default duration is `2147483647` seconds):

```sql
exec z.usp_CollectPerformanceCounters @Interval = 1, @Duration = 60;

select top (50) Date, ObjectName, CounterName, InstanceName, CounterValue, RawValue, BaseValue, ElapsedSeconds
from z.PerformanceCounters
order by Date desc, ObjectName, CounterName, InstanceName;
```

The collector stores UTC sample timestamps on `PS_SchemaZPartitionGenericDateTime`: gauges keep the latest reading, cumulative counts become per-second rates, and ratio/average counters pair with their matching base counters. See [z.usp_CollectPerformanceCounters](reference/z.usp_CollectPerformanceCounters.md) and [z.PerformanceCounters](reference/z.PerformanceCounters.md).

## Error and long-running query Extended Events

The Error and Long Running Query Extended Events collectors automatically create missing server sessions and start stopped ones (requiring server event-session privileges). To prepare the sessions separately ahead of polling:

```sql
exec z.usp_CreateErrorEventSession;
exec z.usp_CreateLongRunningQueryEventSession;
```

Poll from the database holding the destination tables:

```sql
exec z.usp_CollectErrorEvents;
exec z.usp_CollectLongRunningQueryEvents;

select top (20) EventDateUTC, ErrorNumber, Severity, DatabaseName, ErrorMessage, SQLText
from z.ErrorEvent
order by EventDateUTC desc;

select top (20) EventDateUTC, EventName, DurationInMS, CPU, LogicalReads, DatabaseName, SQLText
from z.LongRunningQueryEvent
order by EventDateUTC desc;
```

Schedule polling explicitly if continuous history is needed. Ring-buffer overwrite and SQL Server's 4-MB XML conversion ceiling can still leave gaps between polls; see [Architecture and troubleshooting](architecture.md#operational-limits-and-troubleshooting).

## SQL Trace diagnostics and summaries

`z.usp_CollectTrace` configures and starts four independent native SQL traces (blocked-process reports, long-running queries `> 1.3 s`, SQL errors, and file auto-growth) with no scheduled stop time, then polls them synchronously on a dedicated connection. See [z.usp_CollectTrace](reference/z.usp_CollectTrace.md) and [Trace usage](../../010-Trace/docs/usage.md#bounded-custom-trace) for custom bounded trace setups.

Query retained daily or hourly slow-query duration distributions without starting collection:

```sql
select * from z.fn_TraceLongRunningQueryByDay(7);
select * from z.fn_TraceLongRunningQueryByHour(7) order by Date;
```

Collector failures or cancellation may require `z.usp_TraceCleanup` after the creator session disconnects. Cleanup preserves idle connected owners and leaves unrelated native traces untouched.
