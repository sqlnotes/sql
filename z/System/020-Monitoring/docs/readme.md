# Monitoring

[System documentation](../../docs/readme.md)

Monitoring provides live diagnostic views and explicit history collectors for SQL Server activity, storage space, CPU/memory utilization, performance counters, Extended Events, and SQL Trace presets. Live views answer what is running right now; collectors persist point-in-time snapshots, time-series readings, and diagnostic events for post-incident analysis.

- [Usage and diagnostic workflows](usage.md)
- [Architecture and troubleshooting](architecture.md)
- [Object reference](reference/readme.md)

## Operational scope and prerequisites

- **Live views vs. collectors**: Query live views (`z.v_ActiveSessions`, `z.v_ObjectSpaceUsed`, `z.v_IndexSpaceUsed`, `z.v_CPUMemoryStats`, `z.v_PerformanceCounters`) directly for immediate inspection. Call or schedule collectors explicitly (`z.usp_TakeSnapshotActiveSessions`, `z.usp_CollectCPUMemoryStats`, `z.usp_CollectPerformanceCounters`, `z.usp_CollectSystemHealthEvents`, `z.usp_CollectErrorEvents`, `z.usp_CollectLongRunningQueryEvents`, `z.usp_CollectTrace`) to retain history—installation creates no jobs and starts no collection or server event sessions.
- **Data sensitivity**: Active-session snapshots and query/error events capture SQL text, execution plans, login names, and client details; restrict table access accordingly. `z.usp_CheckDatabaseMail` reconfigures server and `msdb` mail settings rather than performing a read-only check.
- **Dependencies**: Requires the shared System foundation (`z.SeqGeneralID`, `PS_SchemaZPartitionGeneric`, `PS_SchemaZPartitionGenericDateTime`, and `z.usp_AcquireSemaphore`), server DMV/XE permissions (`VIEW SERVER STATE` on SQL Server 2019 or `VIEW SERVER PERFORMANCE STATE` on SQL Server 2022+, plus event-session privileges when creating/starting XE sessions), and [Trace](../../010-Trace/docs/readme.md) for the SQL Trace monitoring presets.
