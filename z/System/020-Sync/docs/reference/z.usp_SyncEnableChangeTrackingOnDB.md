# z.usp_SyncEnableChangeTrackingOnDB

[Sync](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_SyncEnableChangeTrackingOnDB.sql)

## Purpose and behavior

Enables SQL Server Change Tracking at the database level on the current database or a specified database on the same instance. Set `@ExecuteSQL = 0` to inspect the generated script without running it.

The generated batch checks `sys.change_tracking_databases` for `db_id()`. If Change Tracking is already enabled, it does nothing. Otherwise, it verifies that no transaction is open and runs `alter database <db> set change_tracking = on;`.

## Parameters and defaults

```text
@DatabaseName nvarchar(128) = null
@SQL nvarchar(max) = null output
@ExecuteSQL bit = 1
```

- `@DatabaseName`: Target database name on the local SQL Server instance, or `null` for the current database.
- `@SQL`: Receives the generated database-level Change Tracking script.
- `@ExecuteSQL`: `1` (default) executes `@SQL`; `0` returns `@SQL` without executing it.

## Results and side effects

No result set. Populates `@SQL` with the generated batch. When `@ExecuteSQL = 1` and Change Tracking is not yet enabled on the target database, enables database-level Change Tracking using SQL Server's default retention and auto-cleanup settings.

If Change Tracking is not yet enabled and `@@trancount > 0`, the batch prints the `alter database ... set change_tracking = on;` statement and throws error `50000` (`Could not enable change tracking within a transaction on database. Please run the printed query to enable change tracking.`).

## Transactions, permissions, and limits

Sets `nocount, xact_abort on` and starts no transaction of its own. Because `ALTER DATABASE` cannot execute inside a user transaction, call this procedure outside an open transaction whenever Change Tracking is not already enabled on the target database. If Change Tracking is already enabled, calling inside a transaction succeeds as a no-op.

Requires `ALTER` permission on the target database. No custom `CHANGE_RETENTION` or `AUTO_CLEANUP` clauses are added; SQL Server defaults apply.

## Example

```sql
exec z.usp_SyncEnableChangeTrackingOnDB
	@DatabaseName = N'SourceDB';
```

## Dependencies

[z.usp_SyncExecuteSQL](z.usp_SyncExecuteSQL.md), `sys.change_tracking_databases`.
