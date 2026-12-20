# z.v_BackupHistory

[Backup](../readme.md) | [Reference](readme.md) | [Source](../../modules/1020%20Views/z.v_BackupHistory.sql)

## Purpose and behavior

Reports one row per recorded backup set from `msdb.dbo.backupset`, enriched with aggregated media locations from `msdb.dbo.backupmediafamily` and readable duration formatting via `z.fn_FormatDurationMilliseconds`.

Media paths are aggregated with `string_agg` (separated by line feed `nchar(10)`, ordered by `mirror` and `family_sequence_number`) so multi-file or mirrored backup sets still return exactly one row per `BackupSetID`. Columns place database names, operation details, times, sizes, and media locations first, followed by LSNs, server metadata, login name, IDs, and GUIDs.

## Columns and defaults

| Column | Type | Meaning |
| --- | --- | --- |
| DatabaseName | nvarchar(128) | Source database name recorded in `msdb.dbo.backupset` |
| BackupType | varchar(21) | Human-readable backup type (`Full Database`, `Differential Database`, `Transaction Log`, `File or Filegroup`, `Differential File`, `Partial`, `Differential Partial`, or `Other`) |
| BackupStartDate | datetime | Backup start timestamp from `msdb` |
| BackupFinishDate | datetime | Backup finish timestamp from `msdb` |
| DurationSeconds | bigint | Elapsed backup duration in whole seconds |
| Duration | nvarchar(max) | Human-readable duration (`days hh:mm:ss.fff`) from `z.fn_FormatDurationMilliseconds` |
| BackupSizeMB | decimal(20,2) | Uncompressed backup size in MiB (`backup_size / 1048576.`) |
| CompressedBackupSizeMB | decimal(20,2) | Compressed backup size in MiB (`compressed_backup_size / 1048576.`) |
| MediaPaths | nvarchar(max) | Line-feed-delimited physical device paths for the backup's media set |
| RecoveryModel | nvarchar(60) | Database recovery model at backup time |
| IsCopyOnly | bit | `1` when taken with `COPY_ONLY` |
| IsDamaged | bit | `1` when `msdb` marks the backup set damaged |
| HasBackupChecksums | bit | `1` when backup checksums were recorded |
| HasIncompleteMetadata | bit | `1` when metadata is incomplete |
| FirstLSN, LastLSN, CheckpointLSN, DatabaseBackupLSN, DifferentialBaseLSN, ForkPointLSN | numeric(25,0) | Backup LSN boundaries and recovery-fork links |
| ServerName, MachineName | nvarchar(128) | SQL Server instance name and host machine name |
| BackupTypeCode | char(1) | Raw `msdb.dbo.backupset.type` code (`D`, `I`, `L`, `F`, `G`, `P`, `Q`) |
| MediaFamilyCount | bigint | Count of media family rows for the backup's `media_set_id` |
| BackupLoginName | nvarchar(128) | Login recorded in `msdb.dbo.backupset.user_name` |
| BackupSetID, MediaSetID | int | `msdb` backup-set and media-set identifiers |
| BackupSetGUID, DatabaseGUID, FamilyGUID, FirstRecoveryForkGUID, LastRecoveryForkGUID, DifferentialBaseGUID | uniqueidentifier | Backup-set, database-family, recovery-fork, and differential-base GUIDs |

## Constraints and operational limits

- **Read-only local `msdb` view**: Reflects only retained `msdb` records on the local SQL Server instance. Backups copied from another server may have no row here, and purging `msdb` history removes those observations.
- **No media verification**: A recorded `MediaPaths` value does not prove that the file still exists on disk/URL or that a restore chain is complete.
- **Permissions**: Callers need `SELECT` permission on `msdb.dbo.backupset` and `msdb.dbo.backupmediafamily`. Granting access to this view does not grant underlying `msdb` permissions. Media paths can contain sensitive locations; grant access accordingly.

## Example

```sql
select top (50)
	DatabaseName, BackupType, BackupStartDate, BackupFinishDate,
	Duration, BackupSizeMB, CompressedBackupSizeMB, IsCopyOnly, MediaPaths
from z.v_BackupHistory
where DatabaseName = N'Application'
order by BackupFinishDate desc, BackupSetID desc;
```

## Dependencies

`msdb.dbo.backupset`, `msdb.dbo.backupmediafamily`, `z.fn_FormatDurationMilliseconds`.

See Microsoft's [backupset](https://learn.microsoft.com/en-us/sql/relational-databases/system-tables/backupset-transact-sql) reference.
