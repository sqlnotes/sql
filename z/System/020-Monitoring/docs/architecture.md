# Architecture and troubleshooting

[Monitoring](readme.md) · [Usage and diagnostic workflows](usage.md) · [Object reference](reference/readme.md)

Monitoring separates **live diagnostic views** (which query SQL Server DMVs and catalogs directly) from **explicit history collectors** (which persist point-in-time snapshots, time-series metrics, and diagnostic events into partitioned Schema Z tables).

## Diagnostic pipelines

```mermaid
flowchart LR
    subgraph Live["1. Live Activity & Space"]
        DMVExec["sys.dm_exec_* / dm_tran_*"] --> VAct["z.v_ActiveSessions / z.v_ActiveSessionsNoPlan"]
        VAct --> SnapProc["z.usp_TakeSnapshotActiveSessions"]
        SnapProc --> TAct["z.ActiveSessions"]
        DMVPart["sys.dm_db_partition_stats"] --> VSpace["z.v_IndexSpaceUsed / z.v_ObjectSpaceUsed"]
    end

    subgraph Trace["2. SQL Trace Presets & Callbacks"]
        CollectTrace["z.usp_CollectTrace (010-Trace)"] --> TBlocked["z.TraceBlockedProcessReport"]
        CollectTrace --> TLong["z.TraceLongRunningQuery"]
        CollectTrace --> TTraceErr["z.TraceError"]
        CollectTrace --> TGrow["z.TraceFileAutoGrow"]
        TBlocked --> CbBlocked["z.usp_TakeSnapshotActiveSessionsForBlockedProcessReport"]
        CbBlocked --> TBlockedAct["z.TraceBlockedProcessReportActiveSessions"]
        TGrow --> CbGrow["z.usp_TakeSnapshotActiveSessionsForFileAutoGrow"]
        CbGrow --> TGrowAct["z.TraceFileAutoGrowActiveSessions"]
        TLong --> FnSum["z.fn_TraceLongRunningQueryByDay / ByHour"]
    end

    subgraph Resource["3. CPU/Memory & Performance Counters"]
        RingBuf["sys.dm_os_ring_buffers"] --> VCPU["z.v_CPUMemoryStats"]
        VCPU --> PCPU["z.usp_CollectCPUMemoryStats"]
        PCPU --> TCPU["z.CPUMemoryStats"]
        DMVPerf["sys.dm_os_performance_counters"] --> VPerf["z.v_PerformanceCounters + z.v_PerformanceCounterTypes"]
        VPerf --> VPerfDef["z.v_PerformanceCountersDefault"]
        VPerfDef --> PPerf["z.usp_CollectPerformanceCounters"]
        PPerf --> TPerf["z.PerformanceCounters"]
    end

    subgraph XE["4. Extended Events Pipelines"]
        XESys["system_health ring_buffer"] --> PSH["z.usp_CollectSystemHealthEvents"]
        PSH --> FnSH["z.fn_ExtractSystemHealthEvent"]
        FnSH --> TSH["z.SystemHealthEvent"]

        CreateErr["z.usp_CreateErrorEventSession"] -. "ensure session" .-> PErr["z.usp_CollectErrorEvents"]
        PErr --> FnErr["z.fn_ExtractErrorEvent"]
        FnErr --> TErr["z.ErrorEvent"]

        CreateLRQ["z.usp_CreateLongRunningQueryEventSession"] -. "ensure session" .-> PLRQ["z.usp_CollectLongRunningQueryEvents"]
        PLRQ --> FnLRQ["z.fn_ExtractLongRunningQueryEvent"]
        FnLRQ --> TLRQ["z.LongRunningQueryEvent"]
    end
```

## Dependencies and storage conventions

- **Shared System foundation**: Monitoring depends on `z.SeqGeneralID`, `PS_SchemaZPartitionGeneric`, `PS_SchemaZPartitionGenericDateTime`, and `z.usp_AcquireSemaphore`. [Trace](../../010-Trace/docs/readme.md) installs before Monitoring and provides the native SQL Trace framework used by `z.usp_CollectTrace`. See [System documentation](../../docs/readme.md) for deployment order.
- **Partitioning and compression**: All 12 Monitoring tables use `DATA_COMPRESSION = PAGE`.
  - `PS_SchemaZPartitionGeneric` (time-prefixed `bigint` key): `z.ActiveSessions`, `z.TraceBlockedProcessReport`, `z.TraceBlockedProcessReportActiveSessions`, `z.TraceError`, `z.TraceFileAutoGrow`, `z.TraceFileAutoGrowActiveSessions`, and `z.TraceLongRunningQuery`.
  - `PS_SchemaZPartitionGenericDateTime` (`datetime` key): `z.CPUMemoryStats` (local server time), `z.PerformanceCounters` (UTC), `z.SystemHealthEvent` (UTC), `z.ErrorEvent` (UTC), and `z.LongRunningQueryEvent` (UTC).
- **No automatic scheduling or retention**: Installation creates tables, views, functions, and procedures only. It never creates SQL Agent jobs, starts collection, creates server Extended Events sessions, or deletes old rows (shared `010-Partition` maintenance manages partition boundaries and retention).
- **Database Mail**: `z.usp_CheckDatabaseMail` is independent of the four diagnostic pipelines and modifies server configuration and `msdb` mail metadata rather than reading diagnostic state.

## Pipeline details

### Live activity and storage space

`z.v_ActiveSessions` and `z.v_ActiveSessionsNoPlan` read `sys.dm_exec_requests`, session/connection DMVs, snapshot-transaction metrics, and blocker SQL/input-buffer state while excluding `@@SPID`. `z.usp_TakeSnapshotActiveSessions` appends rows to `z.ActiveSessions`. `z.v_IndexSpaceUsed` and `z.v_ObjectSpaceUsed` read `sys.dm_db_partition_stats` and catalog views directly for the current database.

### SQL Trace monitoring presets

`z.usp_CollectTrace` creates and starts four independent native rowset traces via `010-Trace` (`z.usp_TraceCreate`, `z.usp_TraceAddEvents`, `z.usp_TraceAddFilter`, `z.usp_TraceSetTrigger`, `z.usp_TraceStart`, and `z.usp_TraceCollectAndClose`) with no scheduled stop time and polls them on a single dedicated connection. Blocked-process and file-growth traces invoke callback procedures (`z.usp_TakeSnapshotActiveSessionsForBlockedProcessReport` and `z.usp_TakeSnapshotActiveSessionsForFileAutoGrow`) inside the event transaction to capture correlated active requests. Closing a trace retains all collected diagnostic rows. See [Trace architecture](../../010-Trace/docs/architecture.md).

### CPU/memory and performance counter history

`z.usp_CollectCPUMemoryStats` reads `z.v_CPUMemoryStats`, rounds `Date` down to whole local seconds, takes the latest observation per second, and upserts `z.CPUMemoryStats` under an exclusive transaction-owned application lock.

`z.usp_CollectPerformanceCounters` samples `z.v_PerformanceCountersDefault` in a synchronous loop (`@Interval`, `@Duration`), writing latest gauges and interval-calculated rates/ratios/averages to `z.PerformanceCounters` using short per-sample transactions that commit before each wait.

### Extended Events collectors

`z.usp_CreateErrorEventSession` and `z.usp_CreateLongRunningQueryEventSession` idempotently create (if absent) and start (if stopped) server-scoped sessions capturing all databases into 4096-KB `ring_buffer` targets (`ALLOW_SINGLE_EVENT_LOSS`, `MAX_DISPATCH_LATENCY = 30 SECONDS`, `STARTUP_STATE = ON`). `z.usp_CollectErrorEvents` and `z.usp_CollectLongRunningQueryEvents` call their matching creator first, read `target_data`, decode rows through pure XML inline table-valued functions (`z.fn_ExtractErrorEvent`, `z.fn_ExtractLongRunningQueryEvent`), serialize inserts via a transaction-owned semaphore, and deduplicate by `(EventDateUTC, EventName, EventSequence)`.

`z.usp_CollectSystemHealthEvents` reads an already-running `system_health` ring buffer (without creating or modifying it), decodes events through `z.fn_ExtractSystemHealthEvent`, filters out noisy event types, deduplicates within the snapshot by `(EventDateUTC, EventName, EventHash)`, and appends unseen rows to `z.SystemHealthEvent`.

## Operational limits and troubleshooting

- **Empty active-session snapshot**: `z.v_ActiveSessions` and `z.usp_TakeSnapshotActiveSessions` always exclude `@@SPID`. An empty snapshot can mean no other visible requests were running, or the caller lacks `VIEW SERVER STATE` (SQL Server 2019) / `VIEW SERVER PERFORMANCE STATE` (SQL Server 2022+).
- **Concurrent `system_health` collection**: `z.usp_CollectSystemHealthEvents` deduplicates within a single snapshot but does not serialize concurrent callers. Two overlapping calls can select the same missing key, causing one insert to fail against `PK_z_SystemHealthEvent`. Schedule or coordinate calls so they do not overlap.
- **Index space MB compatibility columns**: In `z.v_IndexSpaceUsed`, `SpaceUsedMB`, `SpaceReservedMB`, and `FreeSpaceMB` retain the legacy `8.192 / 1024` conversion. Use the page-count or `*KB` columns (`8 KB` per page) for exact calculations.
- **Extended Events missing events or empty polls**:
  - An empty poll from `z.usp_CollectErrorEvents` or `z.usp_CollectLongRunningQueryEvents` can mean no events have dispatched yet or an existing custom session lacks a `ring_buffer` target. Existing session definitions are preserved and not repaired by create-if-absent calls.
  - Ring buffers are volatile and bounded: stopping a session discards buffered events, old events overwrite under load, `ALLOW_SINGLE_EVENT_LOSS` permits drops, and SQL Server's 4-MB XML conversion ceiling can omit events even when target `MAX_MEMORY = 4096` KB. Inspect `<RingBufferTarget truncated="..." droppedCount="...">` attributes and shorten polling intervals if gaps appear.
- **Performance counter defaults on named instances**: `z.v_PerformanceCountersDefault` filters literal `SQLServer:...` object names; servers using a named-instance prefix (`MSSQL$<InstanceName>:...`) or missing optional categories will return fewer or zero rows.
- **SQL Trace cleanup and reception limits**: If `z.usp_CollectTrace` fails or is cancelled, run `z.usp_TraceCleanup` after the creator session disconnects (cleanup preserves idle connected owners and unrelated native traces). Snapshot callbacks reflect processing time rather than event time, and bounded native trace reads can lose events even with zero reported drops.
- **Transaction ownership**:
  - `z.usp_CollectPerformanceCounters` rejects active caller transactions and `IMPLICIT_TRANSACTIONS ON`.
  - `z.usp_CollectCPUMemoryStats`, `z.usp_CollectErrorEvents`, and `z.usp_CollectLongRunningQueryEvents` allow caller transactions, but on error their `CATCH` block rolls back the entire active transaction (including outer caller work) before rethrowing.
  - `z.usp_TakeSnapshotActiveSessionsForBlockedProcessReport` keeps per-session suppression markers that survive rollback.
