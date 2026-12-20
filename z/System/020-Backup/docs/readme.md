# Backup

[System documentation](../../docs/readme.md)

Use Backup to protect SQL Server databases, restore them to the same or a different database name, manage filesystem backup retention, and inspect backup and restore activity. It works with native SQL Server backup files, local or shared folders, and supported cloud-storage URLs.

- [Usage and examples](usage.md)
- [Architecture and troubleshooting](architecture.md)
- [Backup object reference](reference/readme.md)

## Operational scope

Choose the operation that matches your task:

| Task | Use |
| --- | --- |
| Back up databases sequentially or concurrently | [z.usp_BackupDatabase](reference/z.usp_BackupDatabase.md), using `@Threads = 1` (default) for inline sequential runs or `@Threads > 1` for bounded SQL Server Agent workers |
| Restore databases sequentially or concurrently | [z.usp_RestoreDatabase](reference/z.usp_RestoreDatabase.md), with `@ShowPlan = 1` for previews and silent execution (`@ShowPlan = 0`) logged to [z.BackupRestoreHistory](reference/z.BackupRestoreHistory.md) |
| Remove old filesystem backup files | `@RetentionHours` on `z.usp_BackupDatabase`, or standalone [z.usp_CleanupDatabaseBackups](reference/z.usp_CleanupDatabaseBackups.md) |
| Remove leftover parallel worker objects | `z.usp_WorkerPoolCleanup` ([worker pools](../../010-Jobs/docs/architecture.md#worker-pools)) after an interrupted multi-threaded run |
| Inspect media or recorded operations | [z.usp_ReadBackupHeader](reference/z.usp_ReadBackupHeader.md), [z.usp_ReadBackupFileList](reference/z.usp_ReadBackupFileList.md), [z.BackupRestoreHistory](reference/z.BackupRestoreHistory.md), and the `msdb`/DMV views |

Use [z.usp_BackupDatabase](reference/z.usp_BackupDatabase.md) to process selected databases one at a time (`@Threads = 1`) or concurrently across bounded SQL Server Agent workers (`@Threads > 1`). Destinations include filesystem folders, Azure Blob HTTPS URLs, and S3-compatible URLs (SQL Server 2022+). Server and instance folder names come from `@@servername`. By default, backups use `<BackupFolder>/<Server>/<Instance>/<Database>/<BackupType>/`; set `@CreateServerInstanceFolder = 0` to omit `<Server>/<Instance>/` and `@CreateBackupTypeFolder = 0` to place all backup types directly in `<Database>/`. By default (`@RetentionHours = null`), old backups are not deleted; set `@RetentionHours` to remove expired filesystem backups of that backup type (preserving the latest recovery chain by default), use [z.usp_CleanupDatabaseBackups](reference/z.usp_CleanupDatabaseBackups.md) directly, or use provider lifecycle rules for URL objects.

Windows destinations can use absolute local or UNC paths. Linux destinations use absolute filesystem paths, including mounted network shares. The parameterless Full/Log wrappers ([z.usp_BackupDatabase_Full](reference/z.usp_BackupDatabase_Full.md) and [z.usp_BackupDatabase_Log](reference/z.usp_BackupDatabase_Log.md)) contain a fixed UNC destination; inspect them before use.

[z.usp_RestoreDatabase](reference/z.usp_RestoreDatabase.md) accepts a backup file, a specific HTTP(S)/S3 backup-object URL, or a recursive filesystem folder. Folder scans use recognized filenames to pre-skip system/distribution, excluded, and automatic `ONLINE` databases before opening headers, prioritize matching groups for explicit targets, validate media labels only on selected files, and use a last-log file-list fast path on multi-log chains. Omit `@TargetDatabaseName` to initialize missing user databases and continue matching `RESTORING`/`STANDBY` databases under their source names (optionally filtered with `@Databases` and `@ExcludedDatabases`, and concurrently with `@Threads > 1`). Use `@ShowPlan = 1` to preview commands, file mappings, and outcomes; live execution (`@ShowPlan = 0`) returns no result sets, records every executed step and failure in [z.BackupRestoreHistory](reference/z.BackupRestoreHistory.md), and raises an error if any failure is recorded for that run.

## Inspect history and activity

Inspect subsystem execution history (including failed attempts) in [z.BackupRestoreHistory](reference/z.BackupRestoreHistory.md) without querying `msdb`, native backup sets with [z.v_BackupHistory](reference/z.v_BackupHistory.md), native restores with [z.v_RestoreHistory](reference/z.v_RestoreHistory.md), combined media/restore rows with [z.v_BackupRestore](reference/z.v_BackupRestore.md), and active native commands with [z.v_BackupRestoreRequests](reference/z.v_BackupRestoreRequests.md).

## Prerequisites

Requires SQL Server 2019 or later (S3 URLs require SQL Server 2022 or later) and the shared System foundation. Uses `sys.databases`, `sys.master_files`, `msdb` backup/restore history, filesystem operations, and native backup/restore/create-database commands. Filesystem destinations require SQL Server service-account access. URL destinations require configured SQL Server credentials and storage permissions.

For S3, use [z.usp_CreateS3BackupCredential](reference/z.usp_CreateS3BackupCredential.md) to create the URL-named credential or explicitly rotate its keys.

Use [z.usp_ReadBackupHeader](reference/z.usp_ReadBackupHeader.md) and [z.usp_ReadBackupFileList](reference/z.usp_ReadBackupFileList.md) (with [z.fn_DecodeBackupHeader](reference/z.fn_DecodeBackupHeader.md) and [z.fn_DecodeBackupFileList](reference/z.fn_DecodeBackupFileList.md)) to inspect backup metadata directly.
