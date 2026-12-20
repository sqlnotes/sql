# z.usp_RestoreDatabaseGeneratePlan

[Backup](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_RestoreDatabaseGeneratePlan.sql)

## Purpose and behavior

Internal planning procedure invoked by [z.usp_RestoreDatabase](z.usp_RestoreDatabase.md) to build and validate the restore plan for a single target database family without executing any `RESTORE` commands.

Given the caller's pre-populated temporary inventory and accumulator tables (`#RestoreBackups`, `#RestoreFiles`, `#RestorePlannedPaths`, `#RestorePlan`, `#RestoreTargetState`, `#RestoreFileMap`) and a `@SourceFamilyGUID`, `z.usp_RestoreDatabaseGeneratePlan`:

1. Validates the target database state (`sys.databases`, `sys.database_recovery_status`, `sys.master_files`) and determines whether the operation is an initialization/replacement or a continuation of an existing `RESTORING`/`STANDBY` database.
2. Evaluates legal log-first recovery chains on the newest full's recovery fork (initialization) or the destination's native fork (continuation), using a compatible differential only when it reaches a higher LSN than the log-only route (never after restored logs and never from a `COPY_ONLY` full).
3. Validates `RESTORE LABELONLY` once per distinct selected media file (rejecting striped media with `FamilyCount <> 1`).
4. Resolves file layouts via `z.usp_ReadBackupFileList` and `z.fn_DecodeBackupFileList`, using a last-log `FILELISTONLY` fast path on chains with two or more logs to skip intermediate file-list reads when the file layout is unchanged.
5. Maps destination data, log, and `.standby` undo paths, checks 260-character limits and collisions against existing files, other databases, input backup files, and `#RestorePlannedPaths` across the whole restore batch, and strips managed clauses from `@OtherRestoreOptions` via [z.fn_FilterRestoreOptions](z.fn_FilterRestoreOptions.md).
6. Emits ordered `SINGLEUSER`, `FULL`, `DIFF`, `LOG`, `FINALIZE`, and `ACCESSMODE` commands into `#RestorePlan`, records target metadata in `#RestoreTargetState` and `#RestoreFileMap`, and returns preview result sets when `@ShowPlan = 1`.

Callers should invoke [z.usp_RestoreDatabase](z.usp_RestoreDatabase.md) rather than calling this procedure directly.

## Parameters and defaults

```text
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
@SourceFamilyGUID uniqueidentifier = null,
@Outcome varchar(20) = null output,
@ReachedLSN numeric(25,0) = null output
```

- `@BackupPath` through `@DropConnections`: Mirrors the corresponding parameters on [z.usp_RestoreDatabase](z.usp_RestoreDatabase.md).
- `@SourceFamilyGUID`: Required source database `family_guid` present in the caller's `#RestoreBackups` table.
- `@Outcome` (`output`): Set to `'Planned'` (`@ShowPlan = 1`), `'Initialized'`, `'Advanced'`, or `'AlreadyCurrent'`.
- `@ReachedLSN` (`output`): Highest LSN reached by the planned chain (or the current target redo LSN when `'AlreadyCurrent'`).

## Results and side effects

- **When `@ShowPlan = 0`**: Returns no result sets. Inserts rows into the caller-owned temp tables `#RestorePlannedPaths`, `#RestorePlan`, `#RestoreTargetState`, and `#RestoreFileMap`, and sets `@Outcome` and `@ReachedLSN`.
- **When `@ShowPlan = 1`**: Populates the caller temp tables and returns three preview result sets for the target:
  1. Planned command sequence (`Ordinal`, `DatabaseName`, `IsContinuation`, `BackupType`, `BackupFile`, `Position`, `FirstLSN`, `LastLSN`, `Command`).
  2. File mappings (`FileID`, `LogicalName`, `Type`, `OriginalPath`, `DestinationPath`, `StandbyFile`, `AddedOrdinal`, `DatabaseName`).
  3. Discovery summary (`SourceDatabaseName`, `SourceFamilyGUID`, `DiscoveryMode`, `FilesDiscovered`, `HeadersRead`).
- Does not execute `RESTORE` commands or write to [z.BackupRestoreHistory](z.BackupRestoreHistory.md).

## Transactions, permissions, and limits

- **Caller-managed temp tables required**: Throws error `50000` if any of `#RestoreBackups`, `#RestoreFiles`, `#RestorePlannedPaths`, `#RestorePlan`, `#RestoreTargetState`, or `#RestoreFileMap` is missing or `@SourceFamilyGUID` is `NULL`.
- **Transactions**: Sets `nocount, xact_abort on`; rejects active user transactions (`@@trancount <> 0`) and `IMPLICIT_TRANSACTIONS ON` (`@@options & 2 = 2`).
- **Unsupported targets and layouts**: Rejects system databases, distribution databases, the hosting database, database snapshots, availability-group databases, striped media, `FILESTREAM`/partial layouts, dropped files, reused file IDs/GUIDs, and `STANDBY` version upgrades.
- **Permissions**: Requires catalog visibility (`sys.databases`, `sys.database_recovery_status`, `sys.master_files`, `sys.dm_os_file_exists`), `msdb.dbo.restorehistory`/`backupset` (for `STANDBY` continuation or differential-base checks), and native `RESTORE LABELONLY` / `RESTORE FILELISTONLY` permissions on the backup media.

## Dependencies

`z.fn_IsLinux`, `z.fn_FilterRestoreOptions`, `z.fn_StandardizeFileName`, `z.usp_ReadBackupFileList`, `z.fn_DecodeBackupFileList`, `sys.databases`, `sys.database_recovery_status`, `sys.master_files`, `sys.dm_os_file_exists`, `msdb.dbo.restorehistory`, `msdb.dbo.backupset`.
