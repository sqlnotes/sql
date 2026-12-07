# z.usp_SyncDisableChangeTracking

[Sync](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_SyncDisableChangeTracking.sql)

## Purpose and behavior

Disables SQL Server Change Tracking on a single table in the current database or a specified database on the same instance. Database-level Change Tracking is left untouched; use [z.usp_SyncDisableChangeTrackingOnDB](z.usp_SyncDisableChangeTrackingOnDB.md) to disable Change Tracking across the entire database.

The generated batch checks `sys.change_tracking_tables` for `object_id(@TableName)`. If Change Tracking is enabled on that table, it executes `alter table <schema>.<table> disable change_tracking;`. If the table does not have Change Tracking enabled (or does not exist), the batch succeeds as a no-op.

## Parameters and defaults

```text
@DatabaseName nvarchar(128) = null
@TableName nvarchar(256)
@SQL nvarchar(max) = null output
@ExecuteSQL bit = 1
```

- `@DatabaseName`: Target database name on the local SQL Server instance, or `null` for the current database.
- `@TableName`: Target table name (for example, `N'dbo.Orders'`). Required; cannot be `null` or blank.
- `@SQL`: Receives the generated table-level disable script.
- `@ExecuteSQL`: `1` (default) executes `@SQL`; `0` returns `@SQL` without executing it.

## Results and side effects

No result set. Populates `@SQL` with the generated batch. When `@ExecuteSQL = 1`, disables Change Tracking on the target table if enabled, discarding that table's Change Tracking metadata.

Throws error `50000` if `@TableName` is `null` or whitespace (`Table name is required.`), or if the object is listed in `sys.change_tracking_tables` but cannot be resolved in `sys.tables` (`Could not find table <TableName>.`).

## Transactions, permissions, and limits

Sets `nocount, xact_abort on` and starts no transaction of its own. Requires `ALTER` permission on the target table.

Disabling Change Tracking on a table removes its tracked change history; any sync consumer relying on prior Change Tracking versions for that table will need reinitialization if Change Tracking is re-enabled later.

## Example

```sql
exec z.usp_SyncDisableChangeTracking
	@DatabaseName = N'SourceDB',
	@TableName = N'dbo.Orders';
```

## Dependencies

[z.usp_SyncExecuteSQL](z.usp_SyncExecuteSQL.md), `sys.change_tracking_tables`, `sys.tables`.
