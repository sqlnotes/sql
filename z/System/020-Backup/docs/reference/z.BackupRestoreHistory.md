# z.BackupRestoreHistory

[Backup](../readme.md) | [Reference](readme.md) | [Source](../../baseline/2020%20Tables/z.BackupRestoreHistory.sql)

## Purpose and behavior

Stores partition-managed execution history for backups and restores run through [z.usp_BackupDatabase](z.usp_BackupDatabase.md) and [z.usp_RestoreDatabase](z.usp_RestoreDatabase.md) without requiring callers to query `msdb`.

During live execution (`@ShowPlan = 0`), both procedures return no result sets, write one row per executed step (`FULL`, `DIFF`, `LOG`, or `FINALIZE`) and per discovery, planning, runtime, or incomplete-worker failure under a shared `BatchID`, and raise error `50000` if any `Failed` row is recorded for that run. `@ShowPlan = 1` previews, `AlreadyCurrent` no-ops, `Skipped`, and `Deferred` sources do not write rows.

## Columns and defaults

| Column | Type | Required | Default and meaning |
| --- | --- | --- | --- |
| HistoryID | bigint | Yes | `datediff_big(second, '19000101', getutcdate()) * 268435456 \| next value for z.SeqGeneralID` (`DF_z_BackupRestoreHistory_HistoryID`); clustered primary key and partition key |
| BatchID | uniqueidentifier | Yes | Shared identifier grouping all steps and databases in one `z.usp_BackupDatabase` or `z.usp_RestoreDatabase` run |
| Operation | varchar(10) | Yes | `'Backup'` or `'Restore'` |
| DatabaseName | nvarchar(128) | No | Target database name for the backup or restore step (may be `NULL` for batch-level discovery failures) |
| SourceDatabaseName | nvarchar(128) | No | Source database name recorded from backup headers on restore operations (`NULL` on backups or before header discovery) |
| BackupType | varchar(10) | No | Step type such as `'FULL'`, `'DIFF'`, `'LOG'`, or `'FINALIZE'` |
| RecoveryType | varchar(10) | No | Requested restore recovery mode (`'NORECOVERY'`, `'RECOVERY'`, or `'STANDBY'`); `NULL` on backups |
| IsCopyOnly | bit | No | Reflects `@CopyOnly = 1` or read-only `COPY_ONLY` on backup `FULL`/`LOG` steps, and the source backup header's `IsCopyOnly` flag on restore `FULL`/`DIFF`/`LOG` steps (`NULL` on `FINALIZE`) |
| BackupFile | nvarchar(1024) | No | Physical backup path or URL associated with the step |
| StartTime | datetime2(3) | Yes | UTC start timestamp of the recorded step |
| EndTime | datetime2(3) | Yes | UTC completion or failure timestamp of the recorded step |
| DurationMs | bigint | Yes | Step duration in milliseconds |
| Status | varchar(20) | Yes | `'Succeeded'` or `'Failed'` |
| ErrorNumber | int | No | SQL Server error number when `Status = 'Failed'` (`NULL` on success) |
| ErrorMessage | nvarchar(512) | No | Truncated error message when `Status = 'Failed'` (`NULL` on success) |
| LoginName | nvarchar(128) | Yes | `original_login()` (`DF_z_BackupRestoreHistory_LoginName`) |
| ApplicationName | nvarchar(128) | No | `app_name()` (`DF_z_BackupRestoreHistory_ApplicationName`) |
| HostName | nvarchar(128) | No | `host_name()` (`DF_z_BackupRestoreHistory_HostName`) |
| SessionID | smallint | Yes | `@@spid` (`DF_z_BackupRestoreHistory_SessionID`) |

## Constraints and operational limits

- **Primary key and storage**: `PK_z_BackupRestoreHistory` clustered on `(HistoryID)` with `DATA_COMPRESSION = ROW` on `PS_SchemaZPartitionGeneric(HistoryID)` and no secondary indexes, keeping high-database-count logging lightweight and automatically truncated by [Partition](../../../010-Partition/docs/readme.md) maintenance.
- **Check constraints**:
  - `CK_z_BackupRestoreHistory_Operation`: `Operation in ('Backup', 'Restore')`.
  - `CK_z_BackupRestoreHistory_Status`: `Status in ('Succeeded', 'Failed')`.
- **Native error reporting**: When runtime native `BACKUP` or `RESTORE` execution fails inside T-SQL `TRY...CATCH`, SQL Server exposes the terminating `3013` error to `ERROR_NUMBER()` and `ERROR_MESSAGE()`; check the SQL Server error log for underlying operating-system, media, or LSN details. Compile or option-syntax failures (such as an invalid option clause) record their direct SQL error (such as `155`), and procedure-level validation and planning errors record their specific `50000` message directly.
- **External backups**: Only operations invoked through this subsystem write rows here. Use [z.v_BackupHistory](z.v_BackupHistory.md) and [z.v_RestoreHistory](z.v_RestoreHistory.md) for `msdb` history across all local operations.

## Example

```sql
select top (100)
	HistoryID, BatchID, Operation, DatabaseName, SourceDatabaseName,
	BackupType, RecoveryType, IsCopyOnly, Status, DurationMs,
	StartTime, EndTime, ErrorNumber, ErrorMessage, BackupFile,
	LoginName, ApplicationName, HostName, SessionID
from z.BackupRestoreHistory
order by HistoryID desc;
```

## Dependencies

`z.SeqGeneralID`, `PS_SchemaZPartitionGeneric`.
