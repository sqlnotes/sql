# Jobs

[System documentation](../../docs/readme.md)

Jobs provides readable schedule translation, database-scoped SQL Server Agent service job management (up to ten ordered T-SQL steps per job with automatic database-availability guards), and temporary Agent-backed WorkerPools for parallel T-SQL execution.

- [Usage and examples](usage.md)
- [Architecture and troubleshooting](architecture.md)
- [Object reference](reference/readme.md)

## Execution scope and prerequisites

Jobs delegates scheduling and execution to SQL Server Agent and stores job and schedule metadata in `msdb` using database-specific names (`z_(DatabaseName)_Name` for jobs and `Schema z: [DatabaseName]: <native fields>` for schedules). Run the helpers from the database that owns the work; jobs in the same database can reuse schedules, while different databases receive separate namespaces.

- **Dependencies**: Shared System foundation (`z.fn_SplitString`, `z.usp_AcquireSemaphore`, `z.usp_ReleaseSemaphore`, `z.usp_ExecuteProcedures`, `z.fn_GetFullErrorMessage`, `z.SeqGeneralID`).
- **SQL Server Agent and `msdb`**: SQL Server Agent must be running for scheduled execution and parallel WorkerPools (the helpers do not start the Agent service). Callers require `msdb` permissions to create, update, start, stop, or remove jobs and schedules.
- **Session visibility**: Execution-state helpers (`z.fn_IsSQLAgentRunning`, `z.fn_IsSQLJobRunning`, `z.v_ServiceJobs`, and WorkerPool parent-activity checks) query `sys.dm_exec_sessions` or `sys.dm_exec_requests`, which require `VIEW SERVER STATE` on SQL Server 2019 or `VIEW SERVER PERFORMANCE STATE` on SQL Server 2022 and later to observe other sessions.
- **Normalization vs. execution**: Returned schedule conversion rows describe the translation to native SQL Agent fields; SQL Server Agent remains the final validator when schedules are applied.
