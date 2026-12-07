# z.usp_SyncEnableChangeTracking

[Sync](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_SyncEnableChangeTracking.sql)

## Purpose and behavior

Enables SQL Server Change Tracking on a target database (if not already enabled) and then on a specific table in that database. Set `@ExecuteSQL = 0` to generate the database and table scripts for review without executing them.

The procedure first delegates database-level enablement to [z.usp_SyncEnableChangeTrackingOnDB](z.usp_SyncEnableChangeTrackingOnDB.md), then checks `sys.change_tracking_tables` in the target database and runs `alter table <schema>.<table> enable change_tracking;` only if Change Tracking is not already enabled on that table. Repeated calls on an already-enabled database and table are safe no-ops.

## Parameters and defaults

```text
@DatabaseName nvarchar(128) = null
@TableName nvarchar(256)
@SQL nvarchar(max) = null output
@SQL1 nvarchar(max) = null output
@ExecuteSQL bit = 1
```

- `@DatabaseName`: Target database name on the local SQL Server instance, or `null` for the current database.
- `@TableName`: Target table name (for example, `N'dbo.Orders'`). Required; cannot be `null` or blank.
- `@SQL`: Receives the generated database-level Change Tracking script.
- `@SQL1`: Receives the generated table-level Change Tracking script.
- `@ExecuteSQL`: `1` (default) executes both scripts; `0` returns the generated scripts in `@SQL` and `@SQL1` without executing them.

## Results and side effects

No result set. Populates `@SQL` (database script) and `@SQL1` (table script). When `@ExecuteSQL = 1`, enables Change Tracking on the database and table if not already enabled.

Throws error `50000` in the following cases:

- `@TableName` is `null` or whitespace (`Table name is required.`).
- Change Tracking is not yet enabled on the database and the call runs inside an open transaction (raised by `z.usp_SyncEnableChangeTrackingOnDB`).
- During execution of `@SQL1`, `@TableName` does not match a table in `sys.tables` (`Could not find table <TableName>.`).

## Transactions, permissions, and limits

Sets `nocount, xact_abort on` and starts no transaction of its own. Because `ALTER DATABASE ... SET CHANGE_TRACKING = ON` cannot run inside a user transaction, call this procedure outside an open transaction when Change Tracking is not yet enabled on the target database.

The caller needs `ALTER` permission on the target database (when enabling database-level Change Tracking) and `ALTER` permission on the target table. SQL Server requires the target table to have a primary key before Change Tracking can be enabled. Table-level Change Tracking is enabled with default options (`TRACK_COLUMNS_UPDATED` is not specified, so SQL Server defaults to `OFF`).

## Example

```sql
exec z.usp_SyncEnableChangeTracking
	@DatabaseName = N'SourceDB',
	@TableName = N'dbo.Orders';
```

To inspect the generated scripts without executing them:

```sql
declare @DbSQL nvarchar(max), @TableSQL nvarchar(max);
exec z.usp_SyncEnableChangeTracking
	@DatabaseName = N'SourceDB',
	@TableName = N'dbo.Orders',
	@SQL = @DbSQL output,
	@SQL1 = @TableSQL output,
	@ExecuteSQL = 0;
```

## Dependencies

[z.usp_SyncEnableChangeTrackingOnDB](z.usp_SyncEnableChangeTrackingOnDB.md), [z.usp_SyncExecuteSQL](z.usp_SyncExecuteSQL.md), `sys.change_tracking_tables`, `sys.tables`.
