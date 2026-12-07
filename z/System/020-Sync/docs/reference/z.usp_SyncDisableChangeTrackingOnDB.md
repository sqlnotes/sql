# z.usp_SyncDisableChangeTrackingOnDB

[Sync](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_SyncDisableChangeTrackingOnDB.sql)

## Purpose and behavior

Disables SQL Server Change Tracking on every tracked table in the target database and then disables Change Tracking on the database itself. Set `@ExecuteSQL = 0` to inspect the generated script without running it.

The generated batch checks `sys.change_tracking_databases` for `db_id()`. If Change Tracking is not enabled on the database, it performs no work. Otherwise, it iterates through `sys.change_tracking_tables`, runs `alter table <schema>.<table> disable change_tracking;` for each tracked table, and then runs `alter database <db> set change_tracking = off;`.

## Parameters and defaults

```text
@DatabaseName nvarchar(128) = null
@SQL nvarchar(max) = null output
@ExecuteSQL bit = 1
```

- `@DatabaseName`: Target database name on the local SQL Server instance, or `null` for the current database.
- `@SQL`: Receives the generated database-level disable script.
- `@ExecuteSQL`: `1` (default) executes `@SQL`; `0` returns `@SQL` without executing it.

## Results and side effects

No result set. Populates `@SQL` with the generated batch. When `@ExecuteSQL = 1` and Change Tracking is enabled on the target database, disables Change Tracking on **all** tracked tables in that database (including tables not managed by Sync) and turns off Change Tracking for the database.

## Transactions, permissions, and limits

Sets `nocount, xact_abort on` and starts no transaction of its own. Because `ALTER DATABASE ... SET CHANGE_TRACKING = OFF` cannot execute inside a user transaction, call this procedure outside an open transaction when Change Tracking is enabled on the target database.

Requires `ALTER` permission on every Change Tracking-enabled table in the database and `ALTER` permission on the target database. Verify that no other workloads or consumers rely on Change Tracking in that database before running.

## Example

```sql
exec z.usp_SyncDisableChangeTrackingOnDB
	@DatabaseName = N'SourceDB';
```

## Dependencies

[z.usp_SyncExecuteSQL](z.usp_SyncExecuteSQL.md), `sys.change_tracking_databases`, `sys.change_tracking_tables`.
