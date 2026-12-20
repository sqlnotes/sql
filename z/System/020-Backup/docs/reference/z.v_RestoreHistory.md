# z.v_RestoreHistory

[Backup](../readme.md) | [Reference](readme.md) | [Source](../../modules/1020%20Views/z.v_RestoreHistory.sql)

## Purpose and behavior

Reports one row per recorded restore operation from `msdb.dbo.restorehistory`, left-joined to [z.v_BackupHistory](z.v_BackupHistory.md) on `BackupSetID` so restore history rows remain visible even when the corresponding backup-set metadata is unavailable.

Columns place destination and source database names, restore type, timestamps, backup metadata, and recovery/replace/stop-at options first, followed by LSNs, server metadata, login name, IDs, and GUIDs.

## Columns and defaults

| Column | Type | Meaning |
| --- | --- | --- |
| DestinationDatabaseName | nvarchar(128) | Restored target database name recorded in `msdb.dbo.restorehistory` |
| SourceDatabaseName | nvarchar(128) | Source database name from `z.v_BackupHistory` (`NULL` if backup-set metadata is absent) |
| RestoreType | varchar(15) | Human-readable restore type (`Database`, `Differential`, `Transaction Log`, `File`, `Filegroup`, `Verify Only`, or `Other`) |
| RestoreStartDate | datetime | Recorded start timestamp of the restore operation (`msdb` does not record restore completion time) |
| BackupType | varchar(21) | Source backup type from `z.v_BackupHistory` |
| BackupStartDate, BackupFinishDate | datetime | Source backup start and finish timestamps |
| BackupDuration | nvarchar(max) | Human-readable duration of the source backup from `z.v_BackupHistory` |
| MediaPaths | nvarchar(max) | Aggregated media paths of the source backup set |
| RestoreWithRecovery, RestoreWithReplace | bit | `1` when restored with `RECOVERY` or `REPLACE` |
| StopAt | datetime | Point-in-time `STOPAT` value when specified |
| StopAtMarkName | nvarchar(128) | `STOPATMARK` / `STOPBEFOREMARK` name when specified |
| StopBefore | bit | `1` when `STOPBEFOREMARK` was used |
| IsCopyOnly | bit | Source backup `IsCopyOnly` flag |
| FirstLSN, LastLSN, CheckpointLSN, DatabaseBackupLSN, DifferentialBaseLSN, ForkPointLSN | numeric(25,0) | Source backup LSN boundaries and recovery-fork links |
| SourceServerName | nvarchar(128) | Source SQL Server instance name from `z.v_BackupHistory` |
| RestoreWithRestart | bit | `1` when restored with `RESTART` |
| RestoreTypeCode, BackupTypeCode | char(1) | Raw `msdb` restore and backup type codes |
| MediaFamilyCount | bigint | Count of media family rows for the source backup |
| RestoreLoginName | nvarchar(128) | Login recorded in `msdb.dbo.restorehistory.user_name` |
| RestoreHistoryID, BackupSetID | int | `msdb` restore-history and backup-set identifiers |
| BackupSetGUID, DatabaseGUID, FamilyGUID, FirstRecoveryForkGUID, LastRecoveryForkGUID, DifferentialBaseGUID | uniqueidentifier | Source backup-set, database-family, recovery-fork, and differential-base GUIDs |

## Constraints and operational limits

- **Read-only local `msdb` view**: Reflects only retained `msdb` records on the local SQL Server instance. Purging `msdb` history removes those observations.
- **No completion timestamp or current-database proof**: `RestoreStartDate` is the recorded operation start, not a measured completion time (use [z.BackupRestoreHistory](z.BackupRestoreHistory.md) for subsystem restore durations). Rows belonging to a reused database name do not prove the current database's identity or restore position.
- **Permissions**: Callers need `SELECT` permission on `msdb.dbo.restorehistory`, `msdb.dbo.backupset`, and `msdb.dbo.backupmediafamily`. Granting access to this view does not grant underlying `msdb` permissions.

## Example

```sql
select top (50)
	DestinationDatabaseName, SourceDatabaseName, RestoreType,
	RestoreStartDate, RestoreWithRecovery, RestoreWithReplace, MediaPaths
from z.v_RestoreHistory
where DestinationDatabaseName = N'Application_Test'
order by RestoreHistoryID desc;
```

## Dependencies

`msdb.dbo.restorehistory`, `z.v_BackupHistory`.

See Microsoft's [restorehistory](https://learn.microsoft.com/en-us/sql/relational-databases/system-tables/restorehistory-transact-sql) reference.
