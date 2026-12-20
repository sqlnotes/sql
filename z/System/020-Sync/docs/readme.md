# Sync

[System documentation](../../docs/readme.md)

Sync provides metadata-driven initial loads, incremental data transfers, additive target schema evolution, and per-run progress and history tracking for SQL Server tables and custom ETL queries.

- [Usage and ETL patterns](usage.md)
- [Architecture and limitations](architecture.md)
- [Framework object reference](reference/readme.md)

## Execution scope: same-instance today, cross-server with the external app

Sync is designed around a shared SQL metadata and execution contract in two phases:

- **Phase 1 (available now — `z.usp_SyncOne`, `z.usp_SyncPublication`)**: SQL procedures run directly inside SQL Server to synchronize data **within the same database or between databases on the same SQL Server instance**. `z.usp_SyncPublication` fans out `z.usp_SyncOne` across all active configs in a publication using the `010-Jobs` WorkerPool with separate initialization and incremental pools bounded by `MaxInitializationTasks` and `MaxIncrementalTasks`. Linked servers are not used; both procedures reject connections that specify a remote `ConnectionString`.
- **Phase 2 (planned — external Sync application)**: A separate external Sync application will consume the exact same `z.SyncConnection`, `z.SyncPublication`, `z.SyncConfig`, `z.SyncConfigEvent`, `z.SyncFilter`, `z.SyncSubscriptionInitializationScript`, and `z.SyncProgress` contracts to support **cross-server synchronization** across separate Controller, Source, and Target SQL Server instances.

This module installs the generic framework, seeds the `local` connection (`ConnectionID = 1`) and ten built-in filters (`FilterID` `1`–`10`), and creates no publications or table configs automatically. Applications own their publications, configs, custom queries, and target objects.

Requires SQL Server 2019 or later and the shared System foundation. Callers need permissions to read source metadata and data, enable Change Tracking or Change Data Capture when selected, and create or write target objects. Generated target DDL is additive and idempotent—it never drops or truncates the target table—so callers should ensure source and destination resolve to different physical tables and clear the target table (`TRUNCATE TABLE`, or `DELETE` when foreign keys prevent truncate) before starting or retrying a fresh non-chunked initialization.
