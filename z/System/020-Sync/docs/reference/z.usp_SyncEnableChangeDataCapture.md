# z.usp_SyncEnableChangeDataCapture

[Sync](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_SyncEnableChangeDataCapture.sql)

## Purpose and behavior

Enables SQL Server Change Data Capture (CDC) at the database level (if not already enabled) and then enables a CDC capture instance on a specific table in that database. Set `@ExecuteSQL = 0` to generate both scripts without executing them.

The procedure first calls [z.usp_SyncEnableChangeDataCaptureOnDB](z.usp_SyncEnableChangeDataCaptureOnDB.md) (using its default 15-day retention) to ensure CDC and its SQL Server Agent jobs are configured on the database. It then computes the capture instance name from `@CaptureInstancePrefix`, the table's schema name, and the table's object name:

- Non-empty `@CaptureInstancePrefix` (default `N'SchemaZSync'`): `<CaptureInstancePrefix>_<schema>_<table>`
- `null` or empty (`N''`) `@CaptureInstancePrefix`: `<schema>_<table>`

If that capture instance does not already exist in `cdc.change_tables`, it calls `sys.sp_cdc_enable_table` with `@supports_net_changes = 1`, `@role_name = N'public'`, `@filegroup_name = null`, `@allow_partition_switch = 1`, and the caller's `@IndexName` and `@ColumnList`. Repeated calls for an existing capture instance are safe no-ops.

## Parameters and defaults

```text
@DatabaseName nvarchar(128) = null
@TableName nvarchar(256)
@CaptureInstancePrefix nvarchar(256) = N'SchemaZSync'
@ColumnList nvarchar(max) = null
@IndexName nvarchar(128) = null
@SQL nvarchar(max) = null output
@SQL1 nvarchar(max) = null output
@ExecuteSQL bit = 1
```

- `@DatabaseName`: Target database name on the local SQL Server instance, or `null` for the current database.
- `@TableName`: Target table name (for example, `N'dbo.Orders'`). Required; cannot be `null` or blank.
- `@CaptureInstancePrefix`: Prefix prepended to `<schema>_<table>` to form `@capture_instance`. Pass `null` or `N''` to use `<schema>_<table>` without a prefix.
- `@ColumnList`: Optional comma-separated list of source columns passed to `@captured_column_list` (`null` captures all columns).
- `@IndexName`: Optional unique index name passed to `@index_name` when supporting net changes via a unique index instead of the primary key.
- `@SQL`: Receives the generated database-level CDC script from `z.usp_SyncEnableChangeDataCaptureOnDB`.
- `@SQL1`: Receives the generated table-level CDC enablement script.
- `@ExecuteSQL`: `1` (default) executes both scripts; `0` returns `@SQL` and `@SQL1` without executing them.

## Results and side effects

No defined result set (SQL Server CDC system procedures may emit informational messages). Populates `@SQL` and `@SQL1`. When `@ExecuteSQL = 1`, ensures CDC is enabled on the database and creates the CDC capture table, functions, and metadata for the computed capture instance if missing.

Throws error `50000` in the following cases:

- `@TableName` is `null` or whitespace (`Table name is required.`).
- During execution of `@SQL1`, `@TableName` does not resolve to a database object (`Invalid table name <TableName>.`).
- The computed capture instance name evaluates to `null` (`Invalid capture instance name.`).

## Transactions, permissions, and limits

Sets `nocount, xact_abort on` and starts no transaction of its own. Enabling database-level CDC requires `sysadmin` (or Amazon RDS CDC privileges); enabling table-level CDC requires `db_owner` membership in the target database.

Because `@supports_net_changes = 1` is always enabled, the target table must have a primary key or a unique index (supplied via `@IndexName` if not using the primary key), and `@ColumnList` (when specified) must include the key columns. SQL Server limits `@capture_instance` to 100 characters and allows at most two capture instances per source table.

Note that `@role_name = N'public'` grants CDC read access for this capture instance to all database users; review if your security model requires a dedicated CDC gating role.

## Example

```sql
exec z.usp_SyncEnableChangeDataCapture
	@DatabaseName = N'SourceDB',
	@TableName = N'dbo.Orders';
```

## Dependencies

[z.usp_SyncEnableChangeDataCaptureOnDB](z.usp_SyncEnableChangeDataCaptureOnDB.md), [z.usp_SyncExecuteSQL](z.usp_SyncExecuteSQL.md), `cdc.change_tables`, `sys.sp_cdc_enable_table`.
