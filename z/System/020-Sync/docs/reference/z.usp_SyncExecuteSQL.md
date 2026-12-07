# z.usp_SyncExecuteSQL

[Sync](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_SyncExecuteSQL.sql)

## Purpose and behavior

Executes a dynamic SQL batch in either the current database or another database on the same SQL Server instance. Sync helper procedures use this wrapper to run DDL and metadata batches consistently against a local or cross-database target.

When `@DatabaseName` is `null`, the procedure invokes `sys.sp_executesql` in the current database. When `@DatabaseName` is supplied, it quotes the identifier with `quotename(@DatabaseName)` and invokes `<DatabaseName>.sys.sp_executesql`.

## Parameters and defaults

```text
@DatabaseName sysname = null
@Query nvarchar(max)
```

- `@DatabaseName`: Target database name on the local SQL Server instance, or `null` to run in the current database.
- `@Query`: Dynamic T-SQL batch to execute.

## Results and side effects

Returns the integer return code from `sys.sp_executesql`. Any result sets, informational messages, errors, or data/schema changes come directly from `@Query`.

## Transactions, permissions, and limits

The procedure sets `nocount on`, does not set `xact_abort on`, and starts no transaction of its own; `@Query` runs under the caller's existing transaction and session settings.

The caller must have permission to access `@DatabaseName` (when specified) and to execute all statements inside `@Query` in that database context. This procedure does not accept query parameters; use [z.usp_SyncExecuteSQLWithOutput](z.usp_SyncExecuteSQLWithOutput.md) when the batch must return `nvarchar(max)` output values.

## Example

```sql
declare @Ret int;
exec @Ret = z.usp_SyncExecuteSQL
	@DatabaseName = N'TargetDB',
	@Query = N'select db_name() as CurrentDB;';
```

## Dependencies

`sys.sp_executesql` (in the current database or in `@DatabaseName`).
