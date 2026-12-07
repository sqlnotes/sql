# z.usp_SyncEnableChangeDataCaptureOnDB

[Sync](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_SyncEnableChangeDataCaptureOnDB.sql)

## Purpose and behavior

Enables SQL Server Change Data Capture (CDC) on a target database and ensures its CDC `capture` and `cleanup` SQL Server Agent jobs exist and match Sync's standard configuration. Set `@ExecuteSQL = 0` to inspect the generated script without running it.

The generated batch performs three steps in the target database:

1. **Enable CDC on the database** if `sys.databases.is_cdc_enabled = 0`. On Amazon RDS (detected via `z.fn_IsAmazonRDS() = 1` when `msdb.dbo.rds_cdc_enable_db` exists), it calls `msdb.dbo.rds_cdc_enable_db`; otherwise it calls `sys.sp_cdc_enable_db`.
2. **Skip job changes on replicated databases**: if `dbo.sysarticles` exists and contains at least one row, the batch returns immediately because transactional replication's Log Reader Agent manages log scanning.
3. **Create or reconcile CDC jobs under an exclusive applock**: acquires the session-scoped application lock `CheckCDCJob` (`@LockMode = 'Exclusive'`, `@LockTimeout = -1`), inspects `sys.sp_cdc_help_jobs`, creates missing `capture` or `cleanup` jobs via `sys.sp_cdc_add_job`, and updates existing jobs via `sys.sp_cdc_change_job` if their settings differ from:
   - `capture`: `continuous = 1`, `pollinginterval = 1`, `maxtrans = 1000`, `maxscans = 10000` (started on creation with `@start_job = 1`).
   - `cleanup`: `retention = isnull(@RetentionDays, 15) * 1440` minutes, `threshold = 1500`.

The `CheckCDCJob` application lock is released in both normal completion and error-handling (`catch`) paths.

## Parameters and defaults

```text
@DatabaseName nvarchar(128) = null
@RetentionDays int = 15
@SQL nvarchar(max) = null output
@ExecuteSQL bit = 1
```

- `@DatabaseName`: Target database name on the local SQL Server instance, or `null` for the current database.
- `@RetentionDays`: CDC cleanup retention window in days (converted to minutes as `isnull(@RetentionDays, 15) * 1440`). Passing `null` defaults to `15` days (`21600` minutes); values `<= 0` throw error `50000`.
- `@SQL`: Receives the generated database-level CDC enablement and job-configuration script.
- `@ExecuteSQL`: `1` (default) executes `@SQL`; `0` returns `@SQL` without executing it.

## Results and side effects

No defined result set (SQL Server CDC job procedures may emit informational messages). Populates `@SQL`. When `@ExecuteSQL = 1`, enables CDC on the target database and creates or updates its CDC `capture` and `cleanup` jobs (unless transactional replication articles exist in `dbo.sysarticles`).

Throws error `50000` if `@RetentionDays <= 0` (`@RetentionDays must be greater than 0.`) or if `sys.sp_getapplock` returns a negative code (`Failed to acquire CheckCDCJob applock.`).

## Transactions, permissions, and limits

Sets `nocount, xact_abort on` and starts no transaction of its own. Uses a session-scoped exclusive `sys.sp_getapplock` (`CheckCDCJob`, infinite timeout) to serialize concurrent CDC job checks on the target database.

Requires `sysadmin` (for `sys.sp_cdc_enable_db` on standard SQL Server) or Amazon RDS master/CDC privileges (for `msdb.dbo.rds_cdc_enable_db`), plus permissions to inspect and manage CDC jobs (`sys.sp_cdc_help_jobs`, `sys.sp_cdc_add_job`, `sys.sp_cdc_change_job`).

On non-replicated databases, this procedure enforces Sync's standard `capture` and `cleanup` job parameters, overwriting any previously customized CDC job values. Also note that `z.fn_IsAmazonRDS()` is evaluated when generating `@SQL`, and the resulting flag is embedded in the generated script.

## Example

```sql
exec z.usp_SyncEnableChangeDataCaptureOnDB
	@DatabaseName = N'SourceDB',
	@RetentionDays = 7;
```

## Dependencies

`z.fn_IsAmazonRDS`, [z.usp_SyncExecuteSQL](z.usp_SyncExecuteSQL.md), `sys.databases`, `sys.sp_cdc_enable_db`, `msdb.dbo.rds_cdc_enable_db` (on Amazon RDS), `dbo.sysarticles` (checked when present), `sys.sp_getapplock`, `sys.sp_releaseapplock`, `sys.sp_cdc_help_jobs`, `sys.sp_cdc_add_job`, `sys.sp_cdc_change_job`.
