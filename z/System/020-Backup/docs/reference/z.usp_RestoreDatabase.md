# z.usp_RestoreDatabase

[Object index](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_RestoreDatabase.sql)

Restores one or more user databases from native SQL Server full, differential, and transaction-log backups, or applies newer backups to compatible databases already in `RESTORING` or `STANDBY`. It accepts a single backup file, a recursively searched filesystem folder, or one HTTP(S)/S3 backup-object URL. All paths are interpreted by SQL Server using its service account's access.

During live execution (`@ShowPlan = 0`), `z.usp_RestoreDatabase` returns **no result sets**. Every executed restore step and every failure is logged to [z.BackupRestoreHistory](backup-restore-history.md#zbackuprestorehistory) under one shared `BatchID`, and the procedure raises an error if any `Failed` row is recorded for that run. Start with `@ShowPlan = 1` to preview the planned commands, file mappings, and per-source outcomes without modifying databases or writing history.

## Quick start

```sql
-- 1. Preview a renamed restore with custom data and log folders.
exec z.usp_RestoreDatabase
	@BackupPath = N'D:\Backups\Production\MSSQLSERVER\Sales',
	@TargetDatabaseName = N'Sales_Test',
	@DataFolder = N'E:\Data',
	@LogFolder = N'F:\Log',
	@ShowPlan = 1;

-- 2. Automatic folder restore: initialize missing DBs, continue RESTORING/STANDBY DBs,
--    skip ONLINE DBs, leave targets in NORECOVERY.
exec z.usp_RestoreDatabase
	@BackupPath = N'D:\Backups\Production';

-- 3. Parallel multi-database restore with exclusion filter and RECOVERY.
exec z.usp_RestoreDatabase
	@BackupPath = N'D:\Backups\Production',
	@ExcludedDatabases = N'ScratchDB',
	@RecoveryType = 'RECOVERY',
	@Threads = 4;

-- 4. Replace an existing ONLINE database after disconnecting users.
exec z.usp_RestoreDatabase
	@BackupPath = N'D:\Backups\Sales',
	@TargetDatabaseName = N'Sales_Test',
	@DropConnections = 1,
	@RecoveryType = 'RECOVERY';

-- 5. Continue logs into a readable standby database.
exec z.usp_RestoreDatabase
	@BackupPath = N'D:\Backups\Sales',
	@TargetDatabaseName = N'Sales_Test',
	@RecoveryType = 'STANDBY';
```

## Parameters

| Parameter | Default | What it controls |
| --- | --- | --- |
| `@BackupPath` | *(required)* | Local backup file, recursively searched folder, or one HTTP(S)/S3 backup-object URL |
| `@TargetDatabaseName` | `null` | Destination database name; `null` enables automatic per-source processing |
| `@RecoveryType` | `'NORECOVERY'` | Final state: `NORECOVERY`, `RECOVERY`, or `STANDBY` |
| `@ReplaceExisting` | `1` | Allow replacing an explicitly named existing destination (`0` refuses replacement) |
| `@OtherRestoreOptions` | `N'stats = 10'` | Extra native `RESTORE ... WITH` options; `null` omits extras |
| `@DataFolder`, `@LogFolder` | `null` | Optional directory overrides for newly created data and log files |
| `@StandbyFolder` | `null` | Optional directory for the `.standby` undo file |
| `@UseDefaultFolder` | `1` | For unspecified folders: `1` uses instance defaults; `0` keeps directories recorded in the backup |
| `@ShowPlan` | `0` | `1` returns preview result sets without executing restores or writing history; `0` executes silently |
| `@DropConnections` | `1` | `1` sets an existing `ONLINE` target to `SINGLE_USER WITH ROLLBACK IMMEDIATE` before pending restores |
| `@Threads` | `1` | Maximum concurrent SQL Server Agent worker jobs for multi-database restores (`1` runs inline) |
| `@Databases` | `null` | Optional inclusion filter (`null`, `AllDatabases`, `UserDatabases`, CSV, or JSON string array) |
| `@ExcludedDatabases` | `null` | Optional exclusion filter (CSV or JSON string array) |

```sql
create or alter procedure z.usp_RestoreDatabase
(
	@BackupPath nvarchar(4000),
	@TargetDatabaseName sysname = null,
	@RecoveryType varchar(10) = 'NORECOVERY',
	@ReplaceExisting bit = 1,
	@OtherRestoreOptions nvarchar(max) = N'stats = 10',
	@DataFolder nvarchar(4000) = null,
	@LogFolder nvarchar(4000) = null,
	@StandbyFolder nvarchar(4000) = null,
	@UseDefaultFolder bit = 1,
	@ShowPlan bit = 0,
	@DropConnections bit = 1,
	@Threads int = 1,
	@Databases nvarchar(max) = null,
	@ExcludedDatabases nvarchar(max) = null
)
```

## Folder discovery and fast plan generation

Local folders are searched recursively. A single file or HTTP(S)/S3 URL inspects only that object (remote folders are never enumerated, and URL credentials/transport must already be configured).

To keep folder restores fast even across large backup trees:

- **Pre-header folder skipping**: In folder scans, recognized filenames ([z.fn_DecodeBackupFileName](z.fn_DecodeBackupFileName.md)) for system/distribution databases, databases filtered out by `@Databases` / `@ExcludedDatabases`, and existing `ONLINE`/unavailable/hosting databases in automatic mode are skipped before opening any backup file. Direct single-file/URL calls always read native headers.
- **Explicit-target group priority**: When `@TargetDatabaseName` is specified on a folder, recognized groups matching the target name (or its continuation source name) are inspected first; once a unique matching source chain is complete and no unrecognized files exist, unrelated database groups are never opened.
- **Newest-first lazy discovery**: Recognized files are grouped by server/instance/database prefix and inspected newest-first, reading each file's header at most once (capturing all appended backup sets). Target catalog state is cached once per family, and chain-reachability checks run only after an anchor backup (`FULL` for initialization, or a backup reaching the target's redo LSN for continuation) is found. Older files beyond the complete chain are never opened.
- **Nonconforming filenames**: Files outside the naming convention are inspected after recognized groups. Recognized groups with unopened older files are revisited only when a family spans multiple groups (for example, a late unrecognized differential requiring an older regular full).
- **Selected-media label checks**: `RESTORE LABELONLY` is executed once per distinct selected backup file (rejecting striped media with `FamilyCount <> 1`) rather than on every discovered file.
- **Last-log file-list fast path**: For chains with two or more `LOG` steps, `z.usp_RestoreDatabaseGeneratePlan` probes `RESTORE FILELISTONLY` on the final `LOG` first. When the database file layout is unchanged, intermediate log `FILELISTONLY` reads are skipped. When a file was added or altered, it falls back to scanning intermediate logs in order (reusing the cached final log) to attach `MOVE` clauses to the exact introducing step.

## Source selection and filtering

- **Automatic mode (`@TargetDatabaseName IS NULL`)**: Processes each eligible user database family under its newest header name. Missing databases with a usable full are initialized; sources without a full are deferred. Existing `RESTORING` or `STANDBY` databases are continued; existing `ONLINE` and unavailable databases are skipped even when `@ReplaceExisting = 1`.
- **Explicit target (`@TargetDatabaseName` provided)**:
  - For a missing or replaced target, selects the single usable full-backed family (allowing rename), or—when multiple full-backed families exist—the unique family whose source name matches `@TargetDatabaseName`. Unrelated standalone logs/differentials do not add initialization candidates.
  - For an existing `RESTORING` or `STANDBY` target, matches its native `family_guid` and stops once logs (or a proven differential) reach its current redo LSN, ignoring newer full backups and unrelated databases.
- **Filtering (`@Databases`, `@ExcludedDatabases`)**: Narrow eligible sources by source database name, source-name alias, or (for explicit `@TargetDatabaseName` continuation) the destination name. Pass CSV or a JSON string array such as `N'["Sales,East","Reporting"]'`. `@Databases` treats `null`, `AllDatabases`, and `UserDatabases` as all eligible user databases. Explicitly targeting a database listed in `@ExcludedDatabases` raises an error.
- **System and distribution databases**: `master`, `model`, `msdb`, `tempdb`, `distribution`, any database with `is_distributor = 1`, and the database hosting this procedure are excluded in folder scans without error, and rejected if explicitly named in `@TargetDatabaseName`.
- **Log-first chain selection**: On the newest full's recovery branch (initialization) or the destination's native fork (continuation), logs are preferred when they reach the latest eligible LSN. A matching differential is used only when it reaches farther than the log-only route (never after a restored log, and never from a `COPY_ONLY` full). Unbridgeable gaps fail planning for that database before any restore command runs.
- **Source renames**: If one existing `RESTORING`/`STANDBY` database matches the family and a source-name alias, automatic mode continues that target rather than creating a second copy. Ambiguous alias matches fail that source.

## Destination state and replacement

| Destination state | Explicit `@TargetDatabaseName` | Automatic (`@TargetDatabaseName IS NULL`) |
| --- | --- | --- |
| Missing | Initialize from the unique or name-matched full-backed source | Initialize each source with a full; defer sources without a full |
| `RESTORING` or `STANDBY` | Continue matching native family/fork/LSN | Continue matching native family/fork/LSN |
| Other state, `@ReplaceExisting = 1` | Replace from the unique or name-matched full-backed source | Skip |
| Other state, `@ReplaceExisting = 0` | Error | Skip |

- **Native identity**: Continuation reads `family_guid` and `recovery_fork_guid` from `sys.database_recovery_status` and file identities/redo LSNs from `sys.master_files`. Normal log continuation does not require `msdb` history; `msdb.dbo.restorehistory` is consulted only for `STANDBY` targets lacking native redo metadata or to prove an optional differential base.
- **Explicit fallback on missing identity**: If an explicit `RESTORING`/`STANDBY` target lacks native family/fork metadata, `@ReplaceExisting = 1` plans a replacement; `@ReplaceExisting = 0` fails. `OFFLINE`, `SUSPECT`, and `RECOVERY_PENDING` destinations also require `@ReplaceExisting = 1` and a full backup.
- **Unsupported targets**: Database snapshots and availability-group databases are rejected.
- **Transactions**: Must run outside a user transaction and with `IMPLICIT_TRANSACTIONS OFF`. Rejection runs with `XACT_ABORT ON`. Restores are not wrapped in a cross-step transaction; completed steps remain applied if a later step fails.
- **Connection handling (`@DropConnections`)**: Defaults to `1`. Before restoring an existing `ONLINE` target with pending commands, runs `ALTER DATABASE ... SET SINGLE_USER WITH ROLLBACK IMMEDIATE` (never individual `KILL` statements) and restores the prior access mode afterward if the same target remains `ONLINE`. `RESTORING`, unavailable, and no-op targets skip this step. Set `@DropConnections = 0` to disable it. Note that `REPLACE` can discard unbacked tail log (no tail-log backup is taken), and `NORECOVERY` leaves the database restoring without running access-mode cleanup.

## File destinations and standby

- **Folder resolution**: `@DataFolder` and `@LogFolder` override data and log directories independently. For each unspecified folder, `@UseDefaultFolder = 1` (default) uses `InstanceDefaultDataPath` / `InstanceDefaultLogPath`, while `0` keeps the directory recorded in the backup. Directory existence is validated by native `RESTORE`, not during preview.
- **Continuation**: Existing destination files remain in place; folder parameters apply only to newly introduced files (`AddedOrdinal > 0` in preview), with `MOVE` clauses emitted on the introducing `DIFF` or `LOG` step.
- **Renamed databases**: Replaces the introducing backup's source database name in each new physical filename (or prefixes `<TargetDatabaseName>_` if absent), preserving extensions and suffixes without changing logical names or directory names.
- **Safety checks**: Only complete `ROWS` (`D`) and `LOG` (`L`) layouts are supported (no `FILESTREAM`, dropped files, or reused file IDs/GUIDs). New log files must have `CreateLSN` within that log's LSN interval. All planned destination and standby paths are limited to 260 characters and checked for collisions against existing files, other databases, backup files, and other targets in the same batch before any restore executes.
- **Recovery and `STANDBY`**: Media steps always run with `NORECOVERY`; a separate `FINALIZE` step applies `RECOVERY` or `STANDBY` when requested. `STANDBY` cannot perform a database-version upgrade. When `@StandbyFolder` is `null`, the undo file `<StandardizedTargetName>.standby` is placed beside the primary data file. An already-`STANDBY` target with no pending backups performs no finalization.

## Extra restore options and readable SQL

`@OtherRestoreOptions` appends native `WITH` options to `FULL`, `DIFF`, and `LOG` commands (default `N'stats = 10'`; `null` or whitespace omits extras). [z.fn_FilterRestoreOptions](../../modules/1010%20Functions/z.fn_FilterRestoreOptions.sql) strips procedure-managed top-level clauses (`RECOVERY`, `NORECOVERY`, `STANDBY`, `REPLACE`, `FILE`, and `MOVE`) and preserves all other clauses verbatim:

```sql
restore database [Sales_Test] from disk = N'D:\Backups\Sales.bak'
with move N'Sales' to N'E:\Data\Sales_Test.mdf',
	move N'Sales_log' to N'F:\Log\Sales_Test_log.ldf',
	file = 1, norecovery, stats = 10;
```

Extras do not apply to metadata inspection or standalone `FINALIZE` commands. Live commands are printed with `z.usp_PrintString` before execution.

## Execution, concurrency, history, and errors

All discovery, file mapping, and cross-target path collision checks complete before the first restore runs.

- **Inline fast path**: When `@Threads = 1` (or `null`), or at most one database has planned restore commands (including explicit `@TargetDatabaseName` calls, single-database files/URLs, and log-shipping ticks with one active database), restores run inline in the caller session with no DDL, no `CONTEXT_INFO` mutation, and no SQL Server Agent dependency. Zero-command `AlreadyCurrent` targets verify unchanged destination identity inline. `@Threads <= 0` always throws error `50000`.
- **Parallel execution (`@Threads > 1` with multiple executable databases)**:
  - Requires SQL Server Agent (`z.fn_IsSQLAgentRunning() = 1`), procedure DDL permissions in schema `z`, temporary Agent job management via the `010-Jobs` [worker pool](../../../010-Jobs/docs/architecture.md#worker-pools), and server-state visibility (`VIEW SERVER STATE` on SQL Server 2019; `VIEW SERVER PERFORMANCE STATE` on SQL Server 2022+) for caller-owned worker jobs.
  - Compiles each target into a self-dropping `z.usp_WorkerPool_<ActionID>_Task_<NNNNN>` procedure ordered from largest to smallest planned `TotalBackupSize`, then invokes `z.usp_WorkerPoolStart` with `@WorkerCount = @Threads`.
  - Clears caller `CONTEXT_INFO` to `0x` per the worker-pool contract. If the parent request is cancelled, workers stop claiming new tasks while in-flight restores finish; run `z.usp_WorkerPoolCleanup` if an unexpected termination leaves idle temporary jobs or task procedures behind.
- **No result sets on execution (`@ShowPlan = 0`)**:
  - Live execution returns **zero** result sets.
  - Every executed `FULL`, `DIFF`, `LOG`, and `FINALIZE` step logs a `Succeeded` row (with `IsCopyOnly` populated on media steps) to [z.BackupRestoreHistory](backup-restore-history.md#zbackuprestorehistory) under one shared `BatchID`.
  - Every discovery, planning, identity-drift, runtime step, or incomplete-worker failure logs a `Failed` row under the same `BatchID`. Independent sources continue when another source fails.
  - After all targets finish, `z.usp_RestoreDatabase` inspects `z.BackupRestoreHistory` for that `BatchID` and raises error `50000` (including the failure count, first failure summary, and `BatchID`) if any `Failed` row exists. Explicit-target direct errors log to `z.BackupRestoreHistory` and raise their specific error directly.
- **Preview result sets (`@ShowPlan = 1`)**:
  - Returns no writes to `z.BackupRestoreHistory` and executes no restores.
  - Returns each planned target's command table (`Ordinal`, `DatabaseName`, `IsContinuation`, `BackupType`, `BackupFile`, `Position`, `FirstLSN`, `LastLSN`, `Command`), file-mapping table (`FileID`, `LogicalName`, `Type`, `OriginalPath`, `DestinationPath`, `StandbyFile`, `AddedOrdinal`, `DatabaseName`), and discovery summary (`SourceDatabaseName`, `SourceFamilyGUID`, `DiscoveryMode`, `FilesDiscovered`, `HeadersRead`), followed by the combined outcomes table (`DatabaseName`, `SourceDatabaseName`, `SourceFamilyGUID`, `Status`, `LastLSN`, `ErrorNumber`, `ErrorMessage`, `BackupPath`).

## Requirements

Requires SQL Server 2019 (15.x) or later and database compatibility level 130 or higher (S3 URLs require SQL Server 2022 or later). Metadata inspection does not verify backup pages or reserve paths between preview and execution. See Microsoft's [restore sequences](https://learn.microsoft.com/en-us/sql/relational-databases/backup-restore/plan-and-perform-restore-sequences-full-recovery-model) and [RESTORE arguments](https://learn.microsoft.com/en-us/sql/t-sql/statements/restore-statements-arguments-transact-sql).
