# Architecture and troubleshooting

[Backup](readme.md) · [Usage and examples](usage.md) · [Object reference](reference/readme.md)

Backup wraps SQL Server's native `BACKUP`, `RESTORE`, and `CREATE DATABASE ... AS SNAPSHOT` commands. The subsystem resolves database lists and backup media, manages naming, option filtering, optional filesystem retention, multi-threaded execution via `010-Jobs` [worker pools](../../010-Jobs/docs/architecture.md#worker-pools), and partition-managed execution logging in [z.BackupRestoreHistory](reference/z.BackupRestoreHistory.md).

## Installation and dependencies

The subsystem installs in System's alphabetical child order. Shared System modules precede feature children; System post scripts follow them. See [System documentation](../../docs/readme.md).

Uses server catalogs, `msdb` backup/restore history, filesystem operations, and native backup/restore/create-database commands. Filesystem destinations need SQL Server service-account access; URL destinations need configured SQL Server credentials and storage permissions. Windows supports local folders and UNC shares; Linux uses local or mounted filesystem paths. Multi-threaded backups and restores (`@Threads > 1`) coordinate via `010-Jobs` [worker pools](../../010-Jobs/docs/architecture.md#worker-pools) (`z.usp_WorkerPoolGetNames`, `z.usp_WorkerPoolStart`, `z.usp_WorkerPoolExecutor`, `z.fn_WorkerPoolIsParentActive`, and `z.usp_WorkerPoolCleanup`).

Stop existing backup workers before upgrading. The [Backup post script](../post/DeprecatedObject.sql) removes retired backup/restore objects, including `z.usp_BackupDatabasesParallel`, `z.usp_CleanupBackupRestoreObjects`, `z.usp_RestoreDatabaseExecute`, `z.usp_RestoreDatabaseTarget`, the retired status view, and its trigger. Old backup extended properties are no longer used or maintained; their presence does not affect execution.

## Backup execution flow (sequential vs. `@Threads` WorkerPool)

```mermaid
flowchart TB
    Start["z.usp_BackupDatabase"] --> Validate["Validate inputs, filter options (z.fn_FilterBackupOptions), resolve DBs largest-first"]
    Validate --> Mode{"@Threads > 1 and multiple DBs?"}

    Mode -- "No (inline)" --> InlineLoop["For each DB largest-first"]
    InlineLoop --> InlineDir["Create directory (disk only) + prerequisite FULL if needed"]
    InlineDir --> InlineRun["Execute native BACKUP TO DISK / URL"]
    InlineRun --> InlineRet{"@RetentionHours set (disk)?"}
    InlineRet -- "Yes" --> InlineClean["z.usp_CleanupDatabaseBackups"]
    InlineRet -- "No" --> InlineLog["Log Succeeded / Failed to z.BackupRestoreHistory (shared BatchID)"]
    InlineClean --> InlineLog

    Mode -- "Yes (parallel)" --> AgentCheck["Verify SQL Agent running (z.fn_IsSQLAgentRunning)"]
    AgentCheck --> PoolNames["z.usp_WorkerPoolGetNames (sets parent CONTEXT_INFO)"]
    PoolNames --> GenTasks["Create self-dropping per-DB task procs (largest-first)"]
    GenTasks --> PoolStart["z.usp_WorkerPoolStart launches up to @Threads Agent jobs"]
    PoolStart --> Workers["z.usp_WorkerPoolExecutor claims tasks under per-task semaphores"]
    Workers --> WorkerRun["Each worker runs BACKUP + optional retention + logs to z.BackupRestoreHistory"]
    WorkerRun --> PoolDone["z.usp_WorkerPoolStart waits, clears CONTEXT_INFO, cleans up idle jobs/procs"]

    InlineLog --> Verify["Inspect z.BackupRestoreHistory for shared BatchID"]
    PoolDone --> Verify
    Verify --> AnyFail{"Any Failed or incomplete DB?"}
    AnyFail -- "Yes" --> RaiseErr["Raise summary error 50000"]
    AnyFail -- "No" --> Done["Return silently (0 result sets)"]
```

- **Inline path (`@Threads = 1` or single database)**: Runs directly in the caller session from largest to smallest data-file size: creating directories for filesystem destinations only, executing native `BACKUP TO DISK` or `BACKUP TO URL`, running optional `@RetentionHours` cleanup, and recording outcomes in [z.BackupRestoreHistory](reference/z.BackupRestoreHistory.md) (`PS_SchemaZPartitionGeneric` with `DATA_COMPRESSION = ROW`, truncated automatically by Partition maintenance). If a database fails, the procedure logs the failure, cleans up any newly created partial disk file best-effort without touching pre-existing media, continues to the remaining databases, and raises a summary error at the end.
- **Parallel path (`@Threads > 1` with multiple selected databases)**: Verifies SQL Server Agent is running, allocates a WorkerPool action via `z.usp_WorkerPoolGetNames` (setting the request-bound `CONTEXT_INFO` liveness marker), generates one self-dropping per-database task procedure per target (ordered largest-first) in schema `z`, and delegates job startup, waiting, and cleanup to `z.usp_WorkerPoolStart`. Each temporary Agent job invokes `z.usp_WorkerPoolExecutor`, which checks `z.fn_WorkerPoolIsParentActive` and claims remaining task procedures under per-task session semaphores without duplicate execution. When `z.usp_WorkerPoolStart` finishes (or cleans up after three consecutive 1-second idle checks), `CONTEXT_INFO` is cleared to `0x` and leftover jobs/tasks are removed via `z.usp_WorkerPoolCleanup`. The parent then checks `z.BackupRestoreHistory` for the shared `BatchID` against the selected database list and raises a summary `50000` error if any database failed or did not complete.

## Destinations, retention, and reporting

- **URLs**: Azure HTTPS and S3 URLs use forward slashes on either operating system, retain their case, and skip filesystem directory creation. Server and instance names used in paths come from `@@servername`. Storage credentials and containers/buckets must already exist. S3 requires SQL Server 2022 or later.
- **Filesystem retention**: By default (`@RetentionHours = null`), backups do not delete older files. When `@RetentionHours` is set on `z.usp_BackupDatabase`, both inline backups and Agent workers invoke [z.usp_CleanupDatabaseBackups](reference/z.usp_CleanupDatabaseBackups.md) on each database's filesystem folder after the backup completes, passing `@BackupType` and `@KeepLatestChain`. Cleanup recursively inventories the supplied folder, uses recognized filenames ([z.fn_DecodeBackupFileName](reference/z.fn_DecodeBackupFileName.md)) to pre-filter candidates and skip bulk non-expired log header reads, verifies completion times and LSN/GUID chains from backup headers, and supports separate retention policies per backup type.
- **Independent reporting and snapshots**: [z.v_BackupHistory](reference/z.v_BackupHistory.md), [z.v_RestoreHistory](reference/z.v_RestoreHistory.md), and [z.v_BackupRestore](reference/z.v_BackupRestore.md) read `msdb` reporting history independently; that history does not choose deletion candidates. [z.usp_CreateDatabaseSnapshot](reference/z.usp_CreateDatabaseSnapshot.md) is separate from retention. The parameterless Full/Log wrappers ([z.usp_BackupDatabase_Full](reference/z.usp_BackupDatabase_Full.md) and [z.usp_BackupDatabase_Log](reference/z.usp_BackupDatabase_Log.md)) use a fixed UNC destination; inspect them before use.

## Restore planning and execution flow (filename-first and log-first)

```mermaid
flowchart TD
    RStart["z.usp_RestoreDatabase"] --> Input{"BackupPath kind"}
    Input -- "Folder" --> PreSkip["Scan recursively + z.fn_DecodeBackupFileName pre-skip (system, excluded, auto ONLINE)"]
    PreSkip --> HeaderScan["Read headers newest-first (explicit target groups prioritized; stop once chain complete)"]
    Input -- "Single file or URL" --> DirectHdr["Read native header directly (z.usp_ReadBackupHeader)"]
    HeaderScan --> PlanLoop
    DirectHdr --> PlanLoop

    PlanLoop["For each eligible source family: z.usp_RestoreDatabaseGeneratePlan"] --> Chain["Select log-first chain on target fork (DIFF only if higher LSN, never after log)"]
    Chain --> Label["Validate RESTORE LABELONLY once per selected file (reject striped media)"]
    Label --> FileList["Last-log FILELISTONLY fast path (fallback to intermediate logs if layout changed)"]
    FileList --> MapCheck["Map data/log/standby paths, filter options (z.fn_FilterRestoreOptions), check batch collisions"]

    MapCheck --> Preview{"@ShowPlan = 1?"}
    Preview -- "Yes" --> ShowOut["Return command, file-map, discovery, and outcome result sets (no DB changes, no history)"]
    Preview -- "No" --> ExecMode{"@Threads > 1 and >1 executable DB?"}

    ExecMode -- "No (inline)" --> ExecInline["Run compiled batches inline + log each step/failure to z.BackupRestoreHistory"]
    ExecMode -- "Yes (parallel)" --> ExecPool["Compile per-DB WorkerPool procs (largest TotalBackupSize first) + z.usp_WorkerPoolStart"]
    ExecPool --> ExecVerify["Record any incomplete/planning failures + inspect shared BatchID"]
    ExecInline --> ExecVerify
    ExecVerify --> RFail{"Any Failed row for BatchID?"}
    RFail -- "Yes" --> RRaise["Raise error 50000 with failure summary and BatchID"]
    RFail -- "No" --> RDone["Return silently (0 result sets)"]
```

1. **Fast folder inventory and discovery**: `z.usp_RestoreDatabase` inventories a local file, recursive filesystem folder, or single backup-object URL. In folder scans, recognized filenames pre-skip system/distribution databases, `@Databases`/`@ExcludedDatabases`-excluded databases, and (in automatic mode) existing `ONLINE`/unavailable/hosting databases before reading headers. Explicit `@TargetDatabaseName` folder scans prioritize matching database groups so unrelated databases are not opened once a unique match completes. Native headers establish source identity, recovery fork, LSN coverage, and appended set positions using cached per-family state and lazy route checks; recognized groups are revisited only when a family spans multiple groups.
2. **Per-target plan generation**: [z.usp_RestoreDatabaseGeneratePlan](reference/z.usp_RestoreDatabaseGeneratePlan.md) selects the log-first media sequence (calling [z.fn_FilterRestoreOptions](reference/z.fn_FilterRestoreOptions.md) to strip managed clauses from `@OtherRestoreOptions`), validates `RESTORE LABELONLY` once per distinct selected file (rejecting striped media without probing unselected files), and uses a last-log `RESTORE FILELISTONLY` fast path to skip intermediate log file-list reads when the file layout is unchanged. Output-path reservations protect against collisions across the entire batch before any restore executes.
3. **Preview (`@ShowPlan = 1`)**: Returns the planned commands, file mappings, discovery summaries, and combined outcomes table without executing restores or writing `z.BackupRestoreHistory`.
4. **Silent execution and history verification (`@ShowPlan = 0`)**: Returns **no result sets**. Compiles each executable target into a self-contained T-SQL batch that verifies destination identity, checks standby undo paths, executes restore steps in ordinal order, and logs every executed step (`FULL`, `DIFF`, `LOG`, `FINALIZE`, including `IsCopyOnly`) and failure to `z.BackupRestoreHistory` under one shared `BatchID`. Zero-command `AlreadyCurrent` targets stay inline; `@Threads = 1` or at most one executable target runs inline in the caller session; `@Threads > 1` with multiple executable targets compiles one self-dropping WorkerPool task procedure per database (ordered largest `TotalBackupSize` first) and runs up to `@Threads` temporary Agent jobs via `010-Jobs` WorkerPool. After execution, `z.usp_RestoreDatabase` records any incomplete worker or planning/discovery failures into `z.BackupRestoreHistory` and raises error `50000` if any `Failed` row exists for that run's `BatchID`.

Restores execute outside a user transaction. Completed steps remain applied if a later one fails. `@DropConnections = 1` can place an existing `ONLINE` destination in `SINGLE_USER WITH ROLLBACK IMMEDIATE` and restores the prior access mode while the same destination remains `ONLINE`. Independent sources proceed when another fails; inspect `z.BackupRestoreHistory` for per-step and per-database outcomes.

## Operational limits and troubleshooting

### Backup, destinations, and retention

- **Error `3013` vs. direct errors**: Runtime native `BACKUP` and `RESTORE` failures caught in T-SQL `TRY...CATCH` report SQL Server error `3013` in `z.BackupRestoreHistory` (whereas option syntax failures record their direct SQL error such as `155`, and procedure validation/planning errors record `50000`). Inspect the SQL Server error log for underlying device, OS, or LSN details.
- **Paths and database eligibility**: `z.usp_BackupDatabase` does not prevalidate filesystem paths; check native directory/backup errors and SQL Server service-account access. Windows non-URL forward slashes are normalized to backslashes; a `NULL` `@BackupFolder` falls back to `InstanceDefaultBackupPath`. Unknown or ineligible database selectors can produce no work. Offline databases and snapshots can fail at native `BACKUP` execution.
- **Cloud URLs**: Azure HTTPS and S3 URLs use `BACKUP TO URL` and skip directory creation. A URL is a container or bucket base with an optional prefix. Configure credentials and storage access before use (S3 requires SQL Server 2022 or later); native provider errors propagate.
- **Retention and locked files (`22049`)**: Filesystem retention (`@RetentionHours` on `z.usp_BackupDatabase` or standalone `z.usp_CleanupDatabaseBackups`) operates best-effort without throwing T-SQL exceptions or returning result sets. If a file is locked or cannot be deleted, `master.sys.xp_delete_files` emits extended-procedure error `22049` (severity 16) to the client stream while T-SQL leaves that file on disk and continues deleting remaining eligible files. Schedule standalone cleanup separately if concurrent readers lock expired files and a client-side `22049` message would fail a backup job step.
- **Retention chain rules**: Cleanup recognizes `.bak`, `.copyonly.bak`, `.diff`, `.trn`, and `.copyonly.trn` extensions, pre-filters standard filenames to avoid bulk non-expired log reads, and inspects single-set native headers (`BackupFinishDate`, `IsCopyOnly`, LSN/GUID links) for candidates, custom filenames, and chain anchors while leaving unreadable, in-progress, damaged, and multi-set files untouched. With `@KeepLatestChain = 1` (default), cleanup preserves each database's latest recovery chain (regular `FULL` + latest matching `DIFF` + required `LOG`s when an active `DIFF` exists, letting expired `COPY_ONLY` fulls age out; or newest `FULL` + required `LOG`s when no active `DIFF` applies) along with the prerequisite base chain for all non-expired backups within `@RetentionHours`; pass `@KeepLatestChain = 0` to delete strictly by `BackupFinishDate` cutoff age.
- **Locking and rollback**: Neither `z.usp_BackupDatabase` nor `z.usp_CleanupDatabaseBackups` acquires application locks directly (`z.usp_WorkerPoolExecutor` coordinates concurrent multi-threaded tasks via per-task session semaphores). Cleanup skips invalid inputs and active/implicit transactions quietly. Filesystem actions cannot be rolled back; if a disk backup fails mid-write, `z.usp_BackupDatabase` removes a newly created partial file best-effort without touching pre-existing files.
- **Wrappers and snapshots**: The parameterless Full/Log wrappers contain a fixed UNC destination, and `z.usp_CreateDatabaseSnapshot` has its own path-length and quoting limitations. Review each object's reference page before execution.

### Parallel backup and restore (`@Threads > 1`) issues

- **SQL Server Agent not running or invisible**: Multi-threaded execution checks Agent status first and fails with error `50000` before creating temporary task procedures or jobs. Ensure SQL Server Agent is running and visible (`z.fn_IsSQLAgentRunning`) or use `@Threads = 1`.
- **Worker sessions cannot read parent `CONTEXT_INFO`**: `z.usp_WorkerPoolExecutor` verifies that the parent request's `CONTEXT_INFO` token is still active (`z.fn_WorkerPoolIsParentActive`). Because `z.usp_WorkerPoolStart` creates caller-owned temporary Agent jobs (`@SetJobOwnerToSA = 0`), if the caller login lacks `VIEW SERVER STATE` (SQL Server 2019) or `VIEW SERVER PERFORMANCE STATE` (SQL Server 2022+), workers exit immediately without running tasks, causing the parent to report incomplete tasks (`50000`). Ensure the caller login has server-state visibility (or `sysadmin` membership).
- **Worker job stopped manually and not auto-deleted**: If temporary worker jobs stop running without Agent deleting them, `z.usp_WorkerPoolStart` detects zero running jobs across 3 consecutive 1-second checks, cleans up the idle jobs and remaining task procedures via `z.usp_WorkerPoolCleanup`, and the parent records the incomplete tasks and raises error `50000` from `z.BackupRestoreHistory`.
- **Parent session cancelled or terminated abruptly**: `z.usp_WorkerPoolExecutor` sees `z.fn_WorkerPoolIsParentActive` return `0`, exits its task loop without claiming more tasks, and lets in-flight operations finish and self-delete their jobs. If an unexpected client abort or server shutdown leaves idle temporary jobs or task procedures behind, execute `z.usp_WorkerPoolCleanup` outside any transaction (with server-state visibility) to remove them safely.

### Restore failures

Preview with [z.usp_RestoreDatabase](reference/z.usp_RestoreDatabase.md) `@ShowPlan = 1` before running live restores. During live execution (`@ShowPlan = 0`), inspect [z.BackupRestoreHistory](reference/z.BackupRestoreHistory.md) for the run's `BatchID` (included in the raised error message) to see each succeeded step and every failed database or file.

- **Ambiguous or missing sources**: A missing explicit target selects the unique full-backed source family (allowing rename) or the unique family matching `@TargetDatabaseName` in a multi-database folder; several full backups of one family count once, and unrelated standalone logs/differentials do not add initialization candidates. Use `@Databases` / `@ExcludedDatabases` to narrow multi-database folders. Automatic mode skips existing `ONLINE`/unavailable databases and defers sources without a full.
- **Discovery performance**: Recognized filenames pre-skip system/distribution, filtered-out, and automatic `ONLINE` databases and read headers newest-first only until a complete chain is proven. Nonconforming filenames always require header inspection, so large collections of nonconforming files take longer to plan.
- **Log gaps and differentials**: A log gap, unsupported recovery-fork transition, or unavailable destination progress without a compatible fallback fails planning for that database without executing a partial chain. An incompatible differential is not applied to a different full base, and a differential cannot follow restored logs. Independent sources still continue; any recorded failure in `z.BackupRestoreHistory` raises error `50000`.
- **Paths and file layouts**: Explicit `@DataFolder`/`@LogFolder` override `@UseDefaultFolder` (`1` = instance defaults, `0` = backup directories). Data/log directory existence is validated by native `RESTORE`, not during preview. Continuation keeps existing files in place and applies folder parameters only to newly introduced files (`AddedOrdinal > 0`). File-ID/GUID reuse, removals, striped media, and `FILESTREAM`/partial layouts stop planning.
- **Connections and partial runs**: `@DropConnections = 1` (default) uses `SINGLE_USER WITH ROLLBACK IMMEDIATE` on an existing `ONLINE` target with pending commands. Reconnecting applications can still take the single-user slot. Access-mode cleanup runs only while the same destination remains `ONLINE`; review access mode after a failure or a separate recovery from `NORECOVERY`. Restore errors can leave a partially completed sequence; completed steps are not rolled back.
- **Standby undo files**: Preserve existing `.standby` undo files between calls. No live page verification is implied by `@ShowPlan = 1` or header inspection.
