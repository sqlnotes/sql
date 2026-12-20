# Backup object reference

[Backup](../readme.md)

Choose an object below to run backups, restores, filesystem retention, snapshots, S3 credential management, backup media inspection, or history reporting. Start with [usage and examples](../usage.md) for complete calls, and see [architecture and troubleshooting](../architecture.md) for execution diagrams, planning rules, and operational limits.

## Table

| Object | Responsibility |
| --- | --- |
| [z.BackupRestoreHistory](z.BackupRestoreHistory.md) | Partition-managed execution log for every step and failure from `z.usp_BackupDatabase` and `z.usp_RestoreDatabase` |

## Views

| Object | Responsibility |
| --- | --- |
| [z.v_BackupHistory](z.v_BackupHistory.md) | One row per recorded `msdb` backup set with aggregated media paths, durations, sizes, LSNs, and recovery GUIDs |
| [z.v_RestoreHistory](z.v_RestoreHistory.md) | One row per recorded `msdb` restore operation, retaining rows even when source backup-set metadata is absent |
| [z.v_BackupRestore](z.v_BackupRestore.md) | Combined `msdb` backup, media-family, and restore history (may return multiple rows per backup set) |
| [z.v_BackupRestoreRequests](z.v_BackupRestoreRequests.md) | Active native `BACKUP` and `RESTORE` requests from server DMVs with progress, waits, and statement text |

## Functions

| Object | Responsibility |
| --- | --- |
| [z.fn_DecodeBackupHeader](z.fn_DecodeBackupHeader.md) | Decodes JSON output from `z.usp_ReadBackupHeader` into typed backup-header rows |
| [z.fn_DecodeBackupFileList](z.fn_DecodeBackupFileList.md) | Decodes JSON output from `z.usp_ReadBackupFileList` into typed logical/physical file rows |
| [z.fn_DecodeBackupFileName](z.fn_DecodeBackupFileName.md) | Parses Schema Z standard backup filenames into server, instance, database, timestamp, and backup-type metadata |
| [z.fn_FilterBackupOptions](z.fn_FilterBackupOptions.md) | Strips comments and procedure-managed clauses (`COMPRESSION`, `NO_COMPRESSION`, `DIFFERENTIAL`, `COPY_ONLY`) from `@OtherBackupOptions` |
| [z.fn_FilterRestoreOptions](z.fn_FilterRestoreOptions.md) | Strips procedure-managed clauses (`RECOVERY`, `NORECOVERY`, `STANDBY`, `REPLACE`, `FILE`, `MOVE`) from `@OtherRestoreOptions` |

## Backup, retention, and snapshot procedures

| Object | Responsibility |
| --- | --- |
| [z.usp_BackupDatabase](z.usp_BackupDatabase.md) | Backs up selected databases sequentially (`@Threads = 1`) or concurrently (`@Threads > 1` via WorkerPool) to disk or URL with optional retention |
| [z.usp_BackupDatabase_Full](z.usp_BackupDatabase_Full.md) | Parameterless scheduling wrapper for compressed full backups of `AllDatabases` to a fixed UNC destination |
| [z.usp_BackupDatabase_Log](z.usp_BackupDatabase_Log.md) | Parameterless scheduling wrapper for compressed log backups of `AllDatabases` (skipping `SIMPLE`) to a fixed UNC destination |
| [z.usp_CleanupDatabaseBackups](z.usp_CleanupDatabaseBackups.md) | Deletes expired filesystem backup files by backup type while optionally preserving the latest recovery chain |
| [z.usp_CreateDatabaseSnapshot](z.usp_CreateDatabaseSnapshot.md) | Creates a native read-only database snapshot with sparse files beside the source data files |

## Restore and metadata procedures

| Object | Responsibility |
| --- | --- |
| [z.usp_RestoreDatabase](z.usp_RestoreDatabase.md) | Discovers, plans, previews (`@ShowPlan = 1`), and restores (`@ShowPlan = 0`) one or more user databases sequentially or concurrently |
| [z.usp_RestoreDatabaseGeneratePlan](z.usp_RestoreDatabaseGeneratePlan.md) | Internal planner invoked by `z.usp_RestoreDatabase` to select log-first chains, validate media, map file paths, and generate restore SQL |
| [z.usp_CreateS3BackupCredential](z.usp_CreateS3BackupCredential.md) | Creates or rotates a URL-named SQL Server credential for S3-compatible backup destinations |
| [z.usp_ReadBackupHeader](z.usp_ReadBackupHeader.md) | Executes `RESTORE HEADERONLY` for a disk file or URL and returns the metadata as JSON |
| [z.usp_ReadBackupFileList](z.usp_ReadBackupFileList.md) | Executes `RESTORE FILELISTONLY` for a disk file or URL (and optional file position) and returns the file list as JSON |
