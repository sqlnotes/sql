# z.usp_CleanupDatabaseBackups

[Backup](../readme.md) | [Source](../../modules/1070%20Procedures/z.usp_CleanupDatabaseBackups.sql)

## Purpose and scope

Removes expired `.bak`, `.copyonly.bak`, `.diff`, `.trn` and `.copyonly.trn` backup files recursively under `@BackupFolder` on a best-effort basis without throwing T-SQL exceptions, consulting `sys.databases`, or returning result sets. If a file cannot be deleted (for example, because another process holds it open), `master.sys.xp_delete_files` emits extended-procedure error `22049` (severity 16) to the client stream while T-SQL leaves that file in place and continues deleting remaining eligible candidates.

`z.usp_BackupDatabase` calls this procedure automatically on each database's folder after backing up to disk when `@RetentionHours` is specified, passing `@KeepLatestChain`. You can also schedule `z.usp_CleanupDatabaseBackups` directly against a single database folder, an instance folder, or a multi-database root/log-shipping share—including backups for remote or dropped databases—to apply separate retention windows for `FULL`, `DIFF` and `LOG` backups or to clean up custom filenames outside the standard naming convention.

## Parameters

```sql
create or alter procedure z.usp_CleanupDatabaseBackups
(
	@BackupFolder nvarchar(4000),
	@RetentionHours int,
	@BackupType varchar(10) = null,
	@KeepLatestChain bit = 1
)
```

| Parameter | Description |
| --- | --- |
| `@BackupFolder` | Filesystem folder on Windows (drive or UNC) or Linux to clean recursively (a single database folder, an instance folder, or a multi-database root). Missing or inaccessible folders return quietly. |
| `@RetentionHours` | Retention window in hours. `NULL` or nonpositive values perform no cleanup and return quietly. |
| `@BackupType` | Optional filter (`FULL`, `DIFF`, `LOG`, or `NULL`/`ALL` for all types) so each backup type can use its own retention schedule. |
| `@KeepLatestChain` | When `1` (default), preserves each database's latest recovery chain and the prerequisite base chain for all non-expired backups within `@RetentionHours`. When an active `DIFF` exists against the latest regular `FULL`, the retained latest chain is that regular `FULL`, the latest `DIFF`, and required `LOG`s (`.trn` and `.copyonly.trn`); otherwise, it is the newest `FULL` (regular or `COPY_ONLY`) and its required `LOG`s. In addition, regular `FULL` bases for non-expired `DIFF`s and the chain anchor at or before the retention cutoff (when non-expired `LOG`s exist) are retained so non-expired backups remain restorable. When `0`, deletes expired files strictly by `@RetentionHours`. |

## Retention and latest-chain rules

1. **Filename-guided header inspection and candidate selection**: Only `.bak`, `.copyonly.bak`, `.diff`, `.trn` and `.copyonly.trn` files under `@BackupFolder` are scanned. Standard filenames decoded via [z.fn_DecodeBackupFileName](z.fn_DecodeBackupFileName.md) guide pre-filtering so runs with no expired files return without reading any headers, and active runs skip bulk non-expired `.trn` header reads (probing boundary logs per active folder and falling back to full `.trn` inspection only if multiple `FamilyGUID` values share one folder). Every candidate and chain anchor is verified via [z.usp_ReadBackupHeader](z.usp_ReadBackupHeader.md) using server-local `BackupFinishDate`, `(ServerName, DatabaseName)` grouping, `IsCopyOnly`, and native LSN/GUID chain relationships—ignoring unreadable, in-progress, damaged, incomplete, snapshot, and multi-set files. Files whose `BackupFinishDate` is older than `@RetentionHours` (and whose type matches `@BackupType` when specified) become deletion candidates.
2. **Latest-chain and retention-window protection (`@KeepLatestChain = 1`)**: Independently for each `(ServerName, DatabaseName)` source discovered under `@BackupFolder`, cleanup preserves both the latest recovery chain even when timestamps are older than `@RetentionHours` and the prerequisite base chain for any non-expired `DIFF` or `LOG` within `@RetentionHours`:
   - **Latest chain**: When at least one undamaged `DIFF` matches the latest non-copy-only `FULL` (`d.DifferentialBaseGUID = RegularFull.BackupSetGUID`), keeps that regular `FULL`, the latest matching `DIFF`, and all `LOG` backups on that `FamilyGUID` whose `LastLSN >= Diff.LastLSN`, allowing expired `COPY_ONLY` fulls to age out. When no active `DIFF` applies, keeps the newest `FULL` (regular or `COPY_ONLY`) and all `LOG` backups on that `FamilyGUID` whose `LastLSN >= Full.FirstLSN`.
   - **Non-expired window completeness**: Retains any regular `FULL` matching a non-expired `DIFF` (`d.DifferentialBaseGUID = RegularFull.BackupSetGUID`), and for each `FamilyGUID` with non-expired `LOG` backups (`BackupFinishDate >= cutoff`), also retains the family's anchor at or before `@RetentionHours` (`BackupFinishDate <= cutoff`) and all family `LOG` backups whose `LastLSN` reaches or follows it (`>= Diff.LastLSN` or `>= Full.FirstLSN`). Earlier `LOG` backups superseded before that cutoff anchor can still be deleted when older than `@RetentionHours`.
3. **Pure cutoff mode (`@KeepLatestChain = 0`)**: Deletes all readable single-set files of the selected `@BackupType` whose `BackupFinishDate` is older than `@RetentionHours` across `@BackupFolder` without applying the latest-chain rule, while leaving unreadable and multi-set files untouched.

## Examples

```sql
-- Apply separate retention windows across an entire backup share while keeping each database's latest recovery chain.
exec z.usp_CleanupDatabaseBackups @BackupFolder = N'D:\Backup', @RetentionHours = 336, @BackupType = 'FULL';
exec z.usp_CleanupDatabaseBackups @BackupFolder = N'D:\Backup', @RetentionHours = 72,  @BackupType = 'DIFF';
exec z.usp_CleanupDatabaseBackups @BackupFolder = N'D:\Backup', @RetentionHours = 24,  @BackupType = 'LOG';

-- Pure age-based cleanup on a single database folder regardless of the latest-chain rule.
exec z.usp_CleanupDatabaseBackups @BackupFolder = N'D:\Backup\Sales', @RetentionHours = 168, @KeepLatestChain = 0;
```

## Operational notes

- Assumes SQL Server 2019 (15.x) or later, does not read `sys.databases` or `msdb`, and calls `master.sys.xp_delete_files` inside a `TRY...CATCH` per existing file.
- Acquires no application locks/semaphores, returns no result sets, and returns quietly without errors or deletions on invalid/missing inputs or when called inside an active or implicit transaction. When an eligible file is locked by another process, `master.sys.xp_delete_files` still surfaces native error `22049` (severity 16) on the client stream even though T-SQL continues past the file without aborting.
- Requires SQL Server service-account directory enumeration and file deletion permissions on `@BackupFolder`.
