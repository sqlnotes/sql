# Backup troubleshooting

[Subsystem](readme.md) | [Object reference](reference/readme.md)

`z.usp_BackupDatabase` processes its selected databases on every call (`@Threads = 1` sequentially, or `@Threads > 1` concurrently via `010-Jobs` [worker pools](../../010-Jobs/docs/architecture.md#worker-pools)). If a database backup fails, the failure is recorded in `z.BackupRestoreHistory`, remaining selected databases continue, and a summary error is raised after completion. Runtime native `BACKUP` and `RESTORE` failures caught in T-SQL report SQL Server error `3013` in `z.BackupRestoreHistory` (whereas option syntax failures record their direct SQL error such as `155`); inspect the SQL Server error log for underlying device or LSN details. For multi-threaded runs, inspect `z.BackupRestoreHistory` for the shared run `BatchID` and run `z.usp_WorkerPoolCleanup` if an aborted parent session left behind temporary task procedures or idle Agent jobs. [Backup reference](reference/z.usp_BackupDatabase.md)

The procedure does not prevalidate paths. Check native directory/backup errors and SQL Server service-account access. Filesystem destinations use local or UNC paths on Windows and local or mounted paths on Linux. Windows non-URL forward slashes are normalized to backslashes. A NULL folder falls back to InstanceDefaultBackupPath. Unknown or ineligible database selectors can produce no work. Offline databases and snapshots can fail at native BACKUP execution.

Azure HTTPS and S3 URLs use BACKUP TO URL and skip directory creation. Configure credentials and storage access before use. A URL is a container or bucket base with an optional prefix. S3 requires SQL Server 2022 or later. Native provider errors propagate.

Filesystem retention (`@RetentionHours` on backup procedures or standalone [z.usp_CleanupDatabaseBackups](reference/z.usp_CleanupDatabaseBackups.md)) operates best-effort without throwing T-SQL exceptions or returning result sets: if a file is locked or cannot be deleted, `master.sys.xp_delete_files` emits extended-procedure error `22049` (severity 16) to the client stream while T-SQL leaves that file on disk and continues deleting remaining eligible files. Schedule standalone cleanup separately if concurrent readers lock expired files and a client-side `22049` message would fail a backup job step. Cleanup recognizes `.bak`, `.copyonly.bak`, `.diff`, `.trn` and `.copyonly.trn` extensions, uses standard filenames to pre-filter candidates and avoid bulk non-expired log header reads, and reads native single-set headers (`BackupFinishDate`, `IsCopyOnly`, and LSN/GUID links) for candidates, custom filenames, and chain anchors while leaving unreadable, in-progress, damaged, and multi-set files untouched. With `@KeepLatestChain = 1` (default), cleanup preserves each database's latest recovery chain (regular `FULL` + latest matching `DIFF` + required `LOG`s when an active `DIFF` exists, letting expired `COPY_ONLY` fulls age out; or newest `FULL` + required `LOG`s when no active `DIFF` applies) along with the prerequisite base chain for all non-expired backups within `@RetentionHours`; pass `@KeepLatestChain = 0` to delete strictly by `BackupFinishDate` cutoff age. If a disk backup fails mid-write, `z.usp_BackupDatabase` removes a newly created partial file best-effort without touching pre-existing files.

Neither the backup procedure nor the cleanup helper uses application locks. Filesystem actions cannot be rolled back.

The parameterless Full/Log wrappers contain a fixed UNC destination. The separate snapshot procedure has its own path-length and quoting limitations. Review each callable reference before execution.

## Parallel backup (`@Threads > 1`) issues

- **SQL Server Agent not running or invisible**: Multi-threaded execution checks Agent status first and fails with error `50000` before creating temporary task procedures or jobs. Ensure SQL Server Agent is running and visible (`z.fn_IsSQLAgentRunning`) or use `@Threads = 1`.
- **Worker sessions cannot read parent `CONTEXT_INFO`**: `z.usp_WorkerPoolExecutor` verifies that the parent request's `CONTEXT_INFO` token is still active (`z.fn_WorkerPoolIsParentActive`). Because `z.usp_WorkerPoolStart` creates caller-owned temporary Agent jobs (`@SetJobOwnerToSA = 0`), if the caller login lacks `VIEW SERVER STATE` (SQL Server 2019) or `VIEW SERVER PERFORMANCE STATE` (SQL Server 2022+), workers exit immediately without running tasks, causing the parent to report incomplete tasks (`50000`). Ensure the caller login has server-state visibility (or `sysadmin` membership).
- **Worker job stopped manually and not auto-deleted**: If temporary worker jobs stop running without Agent deleting them, `z.usp_WorkerPoolStart` detects zero running jobs across 3 consecutive 1-second checks, cleans up the idle jobs and remaining task procedures via `z.usp_WorkerPoolCleanup`, and `z.usp_BackupDatabase` raises error `50000` for any selected database missing a completed outcome in `z.BackupRestoreHistory`.
- **Parent session cancelled or terminated abruptly**: `z.usp_WorkerPoolExecutor` sees `z.fn_WorkerPoolIsParentActive` return `0`, exits its task loop without claiming more tasks, and lets in-flight backups finish and self-delete their jobs. If an unexpected client abort or server shutdown leaves idle temporary jobs or task procedures behind, execute `z.usp_WorkerPoolCleanup` outside any transaction (with server-state visibility) to remove them safely.

## Restore failures

Preview with [z.usp_RestoreDatabase](reference/z.usp_RestoreDatabase.md) ShowPlan = 1.
Mixed folders and files containing appended backup sets are supported. Inspect
the selected source and per-database outcomes before execution. A missing explicit
target selects the unique full-backed source family (allowing rename) or the unique
family matching `@TargetDatabaseName` in a multi-database folder; several full backups
of one family count once. Unrelated standalone logs/differentials do not add
initialization candidates. Omit the target for automatic per-source processing;
existing ONLINE/unavailable databases are skipped rather than replaced. Sources
without a full cannot initialize a missing destination. Recognized names permit newest-first header reads
that stop once the chain is complete. Nonconforming names all require headers;
large collections of those files can take longer to plan.
A log gap, unsupported recovery-fork transition or unavailable destination progress
without a compatible fallback stops that database's planning rather than silently
restarting it. Missing optional differential history does not prevent valid native
log continuation. Other automatic sources continue and failures remain visible
in the final outcomes and aggregate execution error.
An incompatible differential is not applied to a different full base. A standalone
differential requires its base already restored without recovery or subsequent
log restores; otherwise provide the full backup folder.

Choose UseDefaultFolder = 1 for instance-default directories or 0 for the backup's
original directories; explicit DataFolder/LogFolder overrides either choice.
Data/log directory existence is not checked during preview; native RESTORE reports
missing directories or access failures without redirecting to another folder.
DropConnections = 1 (the default) uses SINGLE_USER WITH ROLLBACK IMMEDIATE for an
existing ONLINE target with pending commands. Preview shows the action without
changing access mode. Native ALTER DATABASE permissions are needed. Applications
that reconnect can still take the single-user slot. Review access mode after a
failure or separate recovery from NORECOVERY; cleanup requires an ONLINE target.
Check destination directories, SQL Server service-account permissions, encryption
keys, disk capacity and active target connections. DataFolder/LogFolder choose
destinations for new files without moving existing continuation files.
Inspect AddedOrdinal in preview to see which command introduces each file.
File-ID/GUID reuse, removals and unsupported container layouts still stop planning.
Restore errors can leave a partially completed sequence; the procedure does not
undo completed steps.
Keep standby undo files available between restores. No live restore validation is
implied by a successful preview or by reading backup headers.
