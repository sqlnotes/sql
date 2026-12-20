# Trace

[System documentation](../../docs/readme.md)

Trace captures selected SQL Server activity using native SQL Server rowset traces and stores received events in database tables. Choose the events, output columns, and filters you need, collect them on a dedicated connection, and optionally run stored-procedure callbacks after each recorded event.

- [Usage and workflows](usage.md)
- [Architecture and limitations](architecture.md)
- [Framework object reference](reference/readme.md)
- [Monitoring presets](../../020-Monitoring/docs/readme.md)

## Execution scope and prerequisites

Each trace definition in `z.Trace` owns its own native SQL Server rowset trace, receiving table, and optional callbacks, continuing capture until stopped or closed. [Monitoring](../../020-Monitoring/docs/readme.md) builds ready-made diagnostic presets on top of this subsystem.

- **Dedicated connection without MARS**: Create, configure, start, and collect traces on a single dedicated connection outside any active transaction.
- **Permissions**: Callers need SQL Server Trace privileges (`ALTER TRACE`), database permissions to create/write receiving tables and execute callbacks, and full server session visibility (`VIEW SERVER STATE` on SQL Server 2019; `VIEW SERVER PERFORMANCE STATE` on SQL Server 2022+) for abandoned-trace cleanup (`z.usp_TraceCleanup` and `z.usp_TraceCreate`).
- **Best-effort delivery**: Collection reads bounded native `sp_trace_getdata` rowsets, which have known event-loss limits. Successful completion and zero reported drops do not prove complete event reception.
- **Upgrading from shared collectors**: When replacing the former shared-collector installation, the installer automatically closes registered legacy native generations and clears old trace configuration while preserving receiving tables and captured diagnostic data. Run this transition during a maintenance window with collector calls quiesced; native cleanup failures stop installation so unresolved resources can be retried safely.
