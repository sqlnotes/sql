# z.fn_SyncGetChangeDataCaptureInstanceName

[Sync](../readme.md) | [Reference](readme.md) | [Source](../../modules/1010%20Functions/z.fn_SyncGetChangeDataCaptureInstanceName.sql)

## Purpose and parameters

Builds the standard Change Data Capture (CDC) capture instance name used by Sync for a source table: `SchemaZSync_<Schema>_<Table>`. [z.usp_SyncEnableChangeDataCapture](z.usp_SyncEnableChangeDataCapture.md), [z.usp_SyncDisableChangeDataCapture](z.usp_SyncDisableChangeDataCapture.md), and the `ChangeDataCapture` filter (`FilterID = 3`) use this naming convention to locate the Sync-managed capture instance without colliding with application-owned capture instances.

```text
@TableName nvarchar(256)
```

`@TableName` is required (no default) and accepts a one-, two-, three-, or four-part SQL Server object name, quoted or unquoted (for example, `dbo.Orders`, `[sales].[Orders]`, or `Orders`).

## Practical use

```sql
select z.fn_SyncGetChangeDataCaptureInstanceName(N'sales.Orders');
-- Returns: SchemaZSync_sales_Orders

select z.fn_SyncGetChangeDataCaptureInstanceName(N'Orders');
-- Returns: SchemaZSync_dbo_Orders
```

## Result

Returns `nvarchar(256)`. Extracts the table name with `parsename(@TableName, 1)` and the schema name with `isnull(parsename(@TableName, 2), N'dbo')`, then returns `N'SchemaZSync_' + <schema> + N'_' + <table>`.

Returns `NULL` when `@TableName` is `NULL`, empty, or cannot be parsed by `parsename` (for example, more than four parts or invalid identifier quoting).

## Dependencies and limits

Pure string helper with no catalog reads or side effects. It does not verify that the table exists or that CDC is enabled, and it defaults an omitted schema to `dbo` rather than the caller's default schema.
