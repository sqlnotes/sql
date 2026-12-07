# z.usp_SyncDisableChangeDataCaptureOnDB

[Sync](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_SyncDisableChangeDataCaptureOnDB.sql)

## Purpose and behavior

Disables SQL Server Change Data Capture (CDC) on the current database or a specified database on the same instance, removing all CDC metadata, capture instances, change tables, and CDC jobs for that database. Set `@ExecuteSQL = 0` to inspect the generated script without running it.

The generated batch checks `sys.databases` for `is_cdc_enabled = 1` on the target database. If CDC is already disabled, it performs no work. Otherwise:

- **Amazon RDS** (`z.fn_IsAmazonRDS() = 1` and `msdb.dbo.rds_cdc_disable_db` exists): calls `msdb.dbo.rds_cdc_disable_db @CurrentDatabase`.
- **Standard SQL Server**: attempts to stop the CDC `capture` job (`sys.sp_cdc_stop_job @job_type = N'capture'`, ignoring errors if the job is already stopped or absent), then executes `sys.sp_cdc_disable_db` with up to 5 attempts, waiting 1 second between retries when SQL Server raises error `22831` (CDC disable failure, such as transient contention while the capture job stops). Any other error, or error `22831` on the 5th attempt, is rethrown.

## Parameters and defaults

```text
@DatabaseName nvarchar(128) = null
@SQL nvarchar(max) = null output
@ExecuteSQL bit = 1
```

- `@DatabaseName`: Target database name on the local SQL Server instance, or `null` for the current database.
- `@SQL`: Receives the generated database-level CDC disable script.
- `@ExecuteSQL`: `1` (default) executes `@SQL`; `0` returns `@SQL` without executing it.

## Results and side effects

No result set. Populates `@SQL` with the generated script. When `@ExecuteSQL = 1` and CDC is enabled on the target database, disables CDC database-wide, dropping all capture instances, change tables, CDC functions, and CDC Agent jobs for that database.

## Transactions, permissions, and limits

Sets `nocount, xact_abort on` and starts no transaction of its own. Requires `sysadmin` (for `sys.sp_cdc_disable_db` on standard SQL Server) or Amazon RDS master/CDC privileges (for `msdb.dbo.rds_cdc_disable_db`).

Disabling CDC at the database level removes **all** capture instances in that database, including any not created by Sync. Verify that no other consumers rely on CDC in that database before running. Note also that `z.fn_IsAmazonRDS()` is evaluated when generating `@SQL`, and its result is embedded in the generated script.

## Example

```sql
exec z.usp_SyncDisableChangeDataCaptureOnDB
	@DatabaseName = N'SourceDB';
```

## Dependencies

`z.fn_IsAmazonRDS`, [z.usp_SyncExecuteSQL](z.usp_SyncExecuteSQL.md), `sys.databases`, `msdb.dbo.rds_cdc_disable_db` (on Amazon RDS), `sys.sp_cdc_stop_job`, `sys.sp_cdc_disable_db`.
