# Schema Z

Schema Z helps you maintain SQL Server databases: schedule jobs, manage
partitions, collect diagnostics, back up and restore databases, synchronize
tables, and run work in parallel. It also provides shared SQL helpers for text,
dates, metadata, cross-database schema copy, and coordination. Install it in a
database and call its objects through schema `z`.

Start with the [System developer guide](z/System/docs/readme.md). It links to
shared utilities, object references, and the ten feature subsystems (in
deployment order):

- [Jobs](z/System/010-Jobs/docs/readme.md): SQL Agent jobs, schedule helpers, and multi-group WorkerPools.
- [Partition](z/System/010-Partition/docs/readme.md): partition boundaries, retention, atomic partition rename, and cross-database copy.
- [Security](z/System/010-Security/docs/readme.md): login/permission script generators, cross-database principal and permission copy, and orphan-user utilities.
- [Trace](z/System/010-Trace/docs/readme.md): physical rowset SQL Trace configuration, collection, and cleanup.
- [AsyncChannel](z/System/020-AsyncChannel/docs/readme.md): Service Broker asynchronous data delivery, generated codecs, and activator pools.
- [Backup](z/System/020-Backup/docs/readme.md): sequential or parallel backups, multi-source restore planning, retention, and snapshots.
- [Monitoring](z/System/020-Monitoring/docs/readme.md): active-session/space views, diagnostic trace presets, resource/counter collectors, and Extended Events.
- [Sync](z/System/020-Sync/docs/readme.md): initial and incremental data transfers, filters, publications, and progress tracking.
- [TaskQueue](z/System/020-TaskQueue/docs/readme.md): persistent task batches, execution barriers, retries, Agent workers, and crash recovery.
- [CopyMoveSwap](z/System/030-CopyMoveSwap/docs/readme.md): atomic single- and multi-table swaps, Sync-backed online table moves, filegroup migration, indexed-view moves, and database copy workflows.

Use PowerShell 7 and SQL Server 2019 or later. Installation and repeat deployment create or reconcile the hourly maintenance job and clean up eligible orphan schedules in `msdb`. Use `-ShowPlan` to preview files before connecting. [Install and update](z/docs/deploy.md)

For deployment mechanics and authoring scripts, see the
[deployment developer guide](z/docs/readme.md).
