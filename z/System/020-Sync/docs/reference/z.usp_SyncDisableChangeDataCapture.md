# z.usp_SyncDisableChangeDataCapture

[Sync](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_SyncDisableChangeDataCapture.sql)

## Purpose and behavior

Disables SQL Server Change Data Capture (CDC) on a single table in the current database or a specified database on the same instance, targeting either a specific capture instance or all capture instances on that table. Database-level CDC is left untouched; use [z.usp_SyncDisableChangeDataCaptureOnDB](z.usp_SyncDisableChangeDataCaptureOnDB.md) to disable CDC across the entire database.

The capture instance to disable is determined by `@CaptureInstancePrefix`:

- Non-empty string (default `N'SchemaZSync'`): disables `<CaptureInstancePrefix>_<schema>_<table>` if present in `cdc.change_tables`.
- Empty string (`N''`): disables `<schema>_<table>` if present in `cdc.change_tables`.
- `null`: disables **all** capture instances on `@TableName` (`@capture_instance = N'all'`).

The procedure is idempotent: it returns without error if CDC is not enabled on the database, if the table has no rows in `cdc.change_tables`, or if the specified capture instance does not exist.

## Parameters and defaults

```text
@DatabaseName nvarchar(128) = null
@TableName nvarchar(256)
@CaptureInstancePrefix nvarchar(256) = N'SchemaZSync'
@SQL nvarchar(max) = null output
@ExecuteSQL bit = 1
```

- `@DatabaseName`: Target database name on the local SQL Server instance, or `null` for the current database.
- `@TableName`: Target table name (for example, `N'dbo.Orders'`). Required; cannot be `null` or blank.
- `@CaptureInstancePrefix`: Prefix used to compute the capture instance name, `N''` for `<schema>_<table>`, or `null` to disable all capture instances on the table.
- `@SQL`: Receives the generated table-level CDC disable script.
- `@ExecuteSQL`: `1` (default) executes `@SQL`; `0` returns `@SQL` without executing it.

## Results and side effects

No result set. Populates `@SQL` with the generated script. When `@ExecuteSQL = 1`, calls `sys.sp_cdc_disable_table` to drop the targeted capture instance(s) and their associated change tables and CDC functions.

Throws error `50000` in the following cases:

- `@TableName` is `null` or whitespace (`Table name is required.`).
- CDC is enabled on the target database and `@TableName` does not resolve to an object (`Invalid table name <TableName>.`).
- `@CaptureInstancePrefix` is non-null but the computed capture instance name evaluates to `null` (`Invalid capture instance name.`).

## Transactions, permissions, and limits

Sets `nocount, xact_abort on` and starts no transaction of its own. Requires `db_owner` membership in the target database.

Pay close attention to `@CaptureInstancePrefix = null` versus `@CaptureInstancePrefix = N''`: `null` disables **all** capture instances on the table (`N'all'`), whereas `N''` targets only `<schema>_<table>`. If CDC is not enabled on the target database (`sys.databases.is_cdc_enabled = 0`), the batch returns immediately before validating `@TableName`.

## Example

Disable only the default Sync capture instance (`SchemaZSync_dbo_Orders`):

```sql
exec z.usp_SyncDisableChangeDataCapture
	@DatabaseName = N'SourceDB',
	@TableName = N'dbo.Orders';
```

Disable all capture instances on `dbo.Orders`:

```sql
exec z.usp_SyncDisableChangeDataCapture
	@DatabaseName = N'SourceDB',
	@TableName = N'dbo.Orders',
	@CaptureInstancePrefix = null;
```

## Dependencies

[z.usp_SyncExecuteSQL](z.usp_SyncExecuteSQL.md), `sys.databases`, `cdc.change_tables`, `sys.sp_cdc_disable_table`.
