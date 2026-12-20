# Using Backup

[Backup](readme.md) · [Architecture and troubleshooting](architecture.md) · [Object reference](reference/readme.md)

Run these calls from the database containing Schema Z. Both [z.usp_BackupDatabase](reference/z.usp_BackupDatabase.md) and [z.usp_RestoreDatabase](reference/z.usp_RestoreDatabase.md) (with `@ShowPlan = 0`) execute without returning result sets, log every step and failure to [z.BackupRestoreHistory](reference/z.BackupRestoreHistory.md), and raise an error if any failure is recorded for that run.

## Back up databases

Start with a sequential backup (`@Threads = 1`, default) when backing up one database at a time; use `@Threads > 1` for concurrent SQL Server Agent workers.

```sql
exec z.usp_BackupDatabase
	@Databases = N'Application,Reporting',
	@BackupFolder = N'D:/Backup',
	@BackupType = N'FULL';
```

- Pass a JSON string array such as `@Databases = N'["Region,West"]'` for database names containing commas.
- Pass `@CopyOnly = 1` for copy-only full or log backups.
- Pass `@CreateServerInstanceFolder = 0, @CreateBackupTypeFolder = 0` to write directly to `<BackupFolder>\<Database>\` (for example, log shipping).
- Windows accepts slash-separated paths; Linux uses mounted filesystem paths such as `/mnt/backup`. Server and instance path segments come from `@@servername`.

With credentials already configured, use a storage URL base (Azure HTTPS or S3 on SQL Server 2022+):

```sql
exec z.usp_BackupDatabase
	@Databases = N'Application',
	@BackupFolder = N'https://myaccount.blob.core.windows.net/backups/Production',
	@BackupType = N'FULL';

exec z.usp_BackupDatabase
	@Databases = N'Application',
	@BackupFolder = N's3://mybucket.s3.us-west-2.amazonaws.com/backups/Production',
	@BackupType = N'FULL';
```

Override `@BackupFileNameFormat` to customize filename components:

```sql
exec z.usp_BackupDatabase
	@Databases = N'Application',
	@BackupFileNameFormat = N'{ServerName}${DatabaseName}_{yyyyMMdd}_{HHmmssfffffff}';
```

Pass `@RetentionHours` on `z.usp_BackupDatabase` to delete expired filesystem backups of that `@BackupType` automatically while protecting the latest recovery chain (`@KeepLatestChain = 1`), or run [z.usp_CleanupDatabaseBackups](reference/z.usp_CleanupDatabaseBackups.md) directly:

```sql
-- Automatic per-type retention during backup:
exec z.usp_BackupDatabase
	@Databases = N'Application',
	@BackupType = N'Log',
	@BackupFolder = N'D:\Backup',
	@RetentionHours = 48;

-- Standalone cleanup across a database folder or entire backup share:
exec z.usp_CleanupDatabaseBackups
	@BackupFolder = N'D:\Backup',
	@RetentionHours = 48,
	@BackupType = 'LOG',
	@KeepLatestChain = 1;
```

Copy-only `FULL` and `LOG` backups use `.copyonly.bak` and `.copyonly.trn` extensions (including automatic `COPY_ONLY` for read-only databases). URL retention belongs to storage lifecycle policies.

## Parallel backups

Pass `@Threads > 1` on `z.usp_BackupDatabase` to back up multiple databases concurrently through temporary SQL Server Agent worker jobs (`@Threads = 1` or single-database selections run inline):

```sql
exec z.usp_BackupDatabase
	@Databases = N'UserDatabases',
	@BackupType = N'Full',
	@BackupFolder = N'D:\Backups',
	@Threads = 3;
```

Tasks are queued largest-first via [worker pools](../../010-Jobs/docs/architecture.md#worker-pools), share one `BatchID` in [z.BackupRestoreHistory](reference/z.BackupRestoreHistory.md), and raise summary error `50000` if any database failed or did not complete. See [z.usp_BackupDatabase](reference/z.usp_BackupDatabase.md) for the complete contract.

## Restore databases

Start with `@ShowPlan = 1` to preview the selected chain, file destinations, and per-source outcomes without modifying databases or writing history:

```sql
exec z.usp_RestoreDatabase
	@BackupPath = N'D:\Backup\SQL1\MSSQLSERVER\Application',
	@TargetDatabaseName = N'Application_Test',
	@DataFolder = N'E:\Data',
	@LogFolder = N'F:\Log',
	@ShowPlan = 1;
```

Set `@ShowPlan = 0` (default) to execute silently and log each step and failure to [z.BackupRestoreHistory](reference/z.BackupRestoreHistory.md):

- **Explicit `@TargetDatabaseName`**: Initializes a missing target from the unique full-backed source (allowing rename) or the unique name-matched source in a multi-database folder, continues a matching `RESTORING`/`STANDBY` target (ignoring newer fulls), or replaces another existing state when `@ReplaceExisting = 1` (default).
- **Automatic mode (`@TargetDatabaseName IS NULL`)**: Processes each eligible user database under its source name (optionally filtered with `@Databases` and `@ExcludedDatabases`), initializing missing targets, continuing `RESTORING`/`STANDBY` targets, deferring sources without a full, and skipping `ONLINE`, unavailable, system, and replication distribution databases.
- **Fast folder discovery and planning**: Recognized filenames pre-skip system/distribution, excluded, and automatic `ONLINE` databases before opening headers; explicit-target scans prioritize matching database groups; `RESTORE LABELONLY` runs once per selected file; and multi-log chains probe the final log's `FILELISTONLY` first to skip intermediate file-list reads when the file layout is unchanged.
- **Recovery and connections**: Defaults to `@RecoveryType = 'NORECOVERY'` and `@DropConnections = 1` (`SINGLE_USER WITH ROLLBACK IMMEDIATE` on existing `ONLINE` targets with pending commands). Choose `'RECOVERY'` to bring targets online or `'STANDBY'` for read access between restores.
- **File destinations**: Explicit `@DataFolder` / `@LogFolder` win independently; unspecified folders follow `@UseDefaultFolder = 1` (instance defaults) or `0` (backup original directories). During continuation, existing files stay in place and folder options apply only to newly introduced files.
- **Single-object URLs**: HTTP(S) and S3 `@BackupPath` values identify one backup object (no remote folder discovery) using preconfigured SQL Server credentials.
- **Extra options**: `@OtherRestoreOptions` defaults to `N'stats = 10'`; pass `null` to omit extras. Procedure-managed clauses are stripped automatically via [z.fn_FilterRestoreOptions](reference/z.fn_FilterRestoreOptions.md).

Pass `@Threads > 1` to restore multiple databases concurrently through temporary SQL Server Agent worker jobs (single-database targets, single-database files/URLs, and runs with at most one executable database run inline without SQL Agent):

```sql
exec z.usp_RestoreDatabase
	@BackupPath = N'D:\Backups',
	@ExcludedDatabases = N'ScratchDB',
	@RecoveryType = 'RECOVERY',
	@Threads = 4;
```

See [z.usp_RestoreDatabase](reference/z.usp_RestoreDatabase.md) for the complete contract.

## Inspect execution history and live activity

```sql
-- Recent subsystem backup and restore steps (including failures)
select top (100)
	HistoryID, BatchID, Operation, DatabaseName, SourceDatabaseName,
	BackupType, RecoveryType, IsCopyOnly, Status, DurationMs,
	StartTime, EndTime, ErrorNumber, ErrorMessage, BackupFile
from z.BackupRestoreHistory
order by HistoryID desc;

-- Native msdb backup sets and restore history
select top (50) DatabaseName, BackupType, BackupFinishDate, Duration, CompressedBackupSizeMB, MediaPaths
from z.v_BackupHistory
where DatabaseName = N'Application'
order by BackupFinishDate desc, BackupSetID desc;

select top (50) DestinationDatabaseName, SourceDatabaseName, RestoreType, RestoreStartDate, MediaPaths
from z.v_RestoreHistory
where DestinationDatabaseName = N'Application_Test'
order by RestoreHistoryID desc;

-- Currently running native BACKUP or RESTORE commands
select SessionID, Command, Status, PercentComplete, ElapsedDuration, EstimatedRemainingDuration, WaitType
from z.v_BackupRestoreRequests;
```
