# z.v_BackupRestore

[Backup](../readme.md) | [Reference](readme.md) | [Source](../../modules/1020%20Views/z.v_BackupRestore.sql)

## Purpose and behavior

Combines `msdb` backup-set, media-family, media-set, and restore-history tables into a single read-only view so you can see where a backup was written and where it was restored.

Unlike [z.v_BackupHistory](z.v_BackupHistory.md) (one row per backup set) and [z.v_RestoreHistory](z.v_RestoreHistory.md) (one row per restore operation), `z.v_BackupRestore` joins directly to `msdb.dbo.backupmediafamily` and `msdb.dbo.restorehistory`, so a backup set can appear more than once when it spans multiple media files or has multiple restore records.

## Columns and defaults

| Column | Type | Meaning |
| --- | --- | --- |
| DatabaseName | nvarchar(128) | Source database name from `msdb.dbo.backupset` |
| BackupType | varchar(28) | Human-readable backup type (distinguishes `Full Database` vs `Full Copy-Only Database`, `Differential Database Backup`, `Transaction Log`, `File or Filegroup`, `Differential File`, `Partial`, `Differential Partial`) |
| BackupStartDate, BackupFinishDate | datetime | Backup start and finish timestamps |
| DurationInSec | int | Elapsed backup duration in whole seconds |
| Duration | nvarchar(max) | Human-readable duration (`days hh:mm:ss.fff`) from `z.fn_FormatDurationMilliseconds` |
| BackupSizeMB, CompressedBackupSizeMB | decimal(10,2) | Uncompressed and compressed backup sizes in MiB |
| LatestBackupLocation | nvarchar(260) | Physical device path from `msdb.dbo.backupmediafamily.physical_device_name` |
| RestoredDatabaseName | nvarchar(128) | Destination database name from `msdb.dbo.restorehistory` (`NULL` if never restored locally) |
| RestoreDate | datetime | Restore timestamp from `msdb.dbo.restorehistory` |
| RestoreType | varchar(12) | Human-readable restore type (`Database`, `File`, `Filegroup`, `Differential`, `Log`, `Verifyonly`) |
| RestoreWithReplace | bit | `1` when restored with `REPLACE` |
| DeviceType | varchar(25) | Media device type (`Disk`, `Tape`, `Virtual device`, `Azure Storage`, `A permanent backup device`, or `Other Device`) |
| RecoveryModel | nvarchar(60) | Database recovery model at backup time |
| DatabaseBackupLSN, CheckPointLSN, FirstLNS, LastLNS | numeric(25,0) | Backup LSN columns (the existing `FirstLNS` and `LastLNS` column aliases are retained for compatibility) |
| ServerName | nvarchar(128) | Host machine name (`msdb.dbo.backupset.machine_name`) |
| CompatibilityLevel | tinyint | Database compatibility level at backup time |
| CollationName | nvarchar(128) | Database collation name at backup time |
| IsPasswordProtected | bit | `1` when the media set is password-protected |
| BackupSoftware | nvarchar(128) | Software name recorded in `msdb.dbo.backupmediaset` |
| RestoreLoginName | nvarchar(128) | Login that ran the restore (`msdb.dbo.restorehistory.user_name`) |
| BackupSetID | int | `msdb` backup-set identifier |

## Constraints and operational limits

- **Multi-row fan-out**: A backup set with multiple media files or multiple restore records returns multiple rows. Use [z.v_BackupHistory](z.v_BackupHistory.md) or [z.v_RestoreHistory](z.v_RestoreHistory.md) when you need strict one-row-per-set or one-row-per-restore cardinality.
- **No media verification**: A recorded `LatestBackupLocation` does not prove that the file still exists or can be restored.
- **Permissions**: Callers need `SELECT` permission on `msdb.dbo.backupset`, `msdb.dbo.backupmediafamily`, `msdb.dbo.backupmediaset`, and `msdb.dbo.restorehistory`. Granting access to this view does not grant underlying `msdb` permissions.

## Example

```sql
select top (50)
	DatabaseName, BackupType, BackupStartDate, Duration,
	BackupSizeMB, LatestBackupLocation, RestoredDatabaseName, RestoreDate
from z.v_BackupRestore
where DatabaseName = N'Application'
order by BackupStartDate desc;
```

## Dependencies

`msdb.dbo.backupset`, `msdb.dbo.backupmediafamily`, `msdb.dbo.backupmediaset`, `msdb.dbo.restorehistory`, `z.fn_FormatDurationMilliseconds`.
