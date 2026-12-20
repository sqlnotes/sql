# Monitoring reference

[Monitoring](../readme.md)

Choose an object below to inspect table schemas, live diagnostic views, XML/summary functions, or history collectors. Start with [usage and diagnostic workflows](../usage.md) for copy-pasteable queries, and see [architecture and troubleshooting](../architecture.md) for pipeline diagrams, storage conventions, and operational limits.

## Tables

| Object | Responsibility |
| --- | --- |
| [z.ActiveSessions](z.ActiveSessions.md) | Point-in-time active-request snapshots captured by `z.usp_TakeSnapshotActiveSessions` |
| [z.CPUMemoryStats](z.CPUMemoryStats.md) | Retained SQL Server CPU and memory history (at most one row per local second) |
| [z.ErrorEvent](z.ErrorEvent.md) | Decoded SQL Server error Extended Events with UTC timestamp and original XML |
| [z.LongRunningQueryEvent](z.LongRunningQueryEvent.md) | Decoded slow query completion Extended Events with UTC timestamp and original XML |
| [z.PerformanceCounters](z.PerformanceCounters.md) | Sampled raw and calculated SQL Server performance-counter history (UTC) |
| [z.SystemHealthEvent](z.SystemHealthEvent.md) | Deduplicated `system_health` Extended Events with UTC timestamp, MD5 hash, and XML |
| [z.TraceBlockedProcessReport](z.TraceBlockedProcessReport.md) | Blocked-process report events captured by the Monitoring SQL Trace preset |
| [z.TraceBlockedProcessReportActiveSessions](z.TraceBlockedProcessReportActiveSessions.md) | Active-request snapshots correlated with blocked-process trace events via `TraceSequence` |
| [z.TraceError](z.TraceError.md) | SQL error events captured by the Monitoring SQL Trace preset |
| [z.TraceFileAutoGrow](z.TraceFileAutoGrow.md) | Data-file and log-file auto-growth events captured by the Monitoring SQL Trace preset |
| [z.TraceFileAutoGrowActiveSessions](z.TraceFileAutoGrowActiveSessions.md) | Active-request snapshots correlated with file-growth trace events via `TraceSequence` |
| [z.TraceLongRunningQuery](z.TraceLongRunningQuery.md) | Slow-query events (`> 1.3 s`) captured by the Monitoring SQL Trace preset |

## Views

| Object | Responsibility |
| --- | --- |
| [z.v_ActiveSessions](z.v_ActiveSessions.md) | Live executing requests (excluding `@@SPID`) with SQL text, XML query plans, waits, and blocker details |
| [z.v_ActiveSessionsNoPlan](z.v_ActiveSessionsNoPlan.md) | Same columns as `z.v_ActiveSessions` with typed `NULL` `QueryPlan` and no plan DMV lookup |
| [z.v_CPUMemoryStats](z.v_CPUMemoryStats.md) | Recent CPU and memory readings decoded from `RING_BUFFER_SCHEDULER_MONITOR` |
| [z.v_IndexSpaceUsed](z.v_IndexSpaceUsed.md) | Per-index-partition row counts and used, reserved, free, in-row, LOB, and overflow space |
| [z.v_ObjectSpaceUsed](z.v_ObjectSpaceUsed.md) | Per-object aggregated row counts, reserved, data, index, and unused space in KB |
| [z.v_PerformanceCounters](z.v_PerformanceCounters.md) | Live `sys.dm_os_performance_counters` rows enriched with counter-type names and descriptions |
| [z.v_PerformanceCountersDefault](z.v_PerformanceCountersDefault.md) | Curated subset of live performance counters sampled by `z.usp_CollectPerformanceCounters` |
| [z.v_PerformanceCounterTypes](z.v_PerformanceCounterTypes.md) | Static lookup describing SQL Server's six documented performance counter types |

## Functions

| Object | Responsibility |
| --- | --- |
| [z.fn_ExtractErrorEvent](z.fn_ExtractErrorEvent.md) | Pure XML inline decoder for `error_reported` ring-buffer payloads |
| [z.fn_ExtractLongRunningQueryEvent](z.fn_ExtractLongRunningQueryEvent.md) | Pure XML inline decoder for query-completion ring-buffer payloads |
| [z.fn_ExtractSystemHealthEvent](z.fn_ExtractSystemHealthEvent.md) | Pure XML inline decoder for `system_health` ring-buffer payloads with UTC normalization and MD5 hash |
| [z.fn_TraceLongRunningQueryByDay](z.fn_TraceLongRunningQueryByDay.md) | Aggregates retained `z.TraceLongRunningQuery` rows by calendar day and duration bucket |
| [z.fn_TraceLongRunningQueryByHour](z.fn_TraceLongRunningQueryByHour.md) | Aggregates retained `z.TraceLongRunningQuery` rows by date/hour and duration bucket |

## Snapshot & Trace Preset Procedures

| Object | Responsibility |
| --- | --- |
| [z.usp_TakeSnapshotActiveSessions](z.usp_TakeSnapshotActiveSessions.md) | Appends current `z.v_ActiveSessions` rows into `z.ActiveSessions` |
| [z.usp_CollectTrace](z.usp_CollectTrace.md) | Creates, starts, and synchronously collects the four Monitoring SQL Trace presets on one connection |
| [z.usp_TakeSnapshotActiveSessionsForBlockedProcessReport](z.usp_TakeSnapshotActiveSessionsForBlockedProcessReport.md) | Trace callback saving active requests (without query plans) for blocked-process reports with noise suppression |
| [z.usp_TakeSnapshotActiveSessionsForFileAutoGrow](z.usp_TakeSnapshotActiveSessionsForFileAutoGrow.md) | Trace callback saving active requests (via `z.v_ActiveSessionsNoPlan`) for file auto-growth events |

## Resource & Mail Procedures

| Object | Responsibility |
| --- | --- |
| [z.usp_CollectCPUMemoryStats](z.usp_CollectCPUMemoryStats.md) | Persists latest per-second CPU/memory observations from `z.v_CPUMemoryStats` into `z.CPUMemoryStats` |
| [z.usp_CollectPerformanceCounters](z.usp_CollectPerformanceCounters.md) | Samples `z.v_PerformanceCountersDefault` at `@Interval` for `@Duration` and persists calculated metrics to `z.PerformanceCounters` |
| [z.usp_CheckDatabaseMail](z.usp_CheckDatabaseMail.md) | Configures server Database Mail and `msdb` profile/account settings for Office 365 SMTP |

## Extended Events Procedures

| Object | Responsibility |
| --- | --- |
| [z.usp_CollectSystemHealthEvents](z.usp_CollectSystemHealthEvents.md) | Reads the running `system_health` ring buffer, filters noisy events, and saves new rows to `z.SystemHealthEvent` |
| [z.usp_CreateErrorEventSession](z.usp_CreateErrorEventSession.md) | Idempotently creates and starts the `SchemaZ Error Events` server Extended Events session |
| [z.usp_CollectErrorEvents](z.usp_CollectErrorEvents.md) | Ensures the error session is running and persists deduplicated error events to `z.ErrorEvent` |
| [z.usp_CreateLongRunningQueryEventSession](z.usp_CreateLongRunningQueryEventSession.md) | Idempotently creates and starts the `SchemaZ Long Running Query Events` server Extended Events session |
| [z.usp_CollectLongRunningQueryEvents](z.usp_CollectLongRunningQueryEvents.md) | Ensures the slow-query session is running and persists deduplicated completion events to `z.LongRunningQueryEvent` |
