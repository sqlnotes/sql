# z.usp_SyncExecuteSQLWithOutput

[Sync](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_SyncExecuteSQLWithOutput.sql)

## Purpose and behavior

Executes a dynamic SQL batch in either the current database or another database on the same SQL Server instance while passing two `nvarchar(max) output` parameters (`@Output1` and `@Output2`) into and out of the batch.

When `@DatabaseName` is `null`, the procedure invokes `sys.sp_executesql` in the current database. When `@DatabaseName` is supplied, it quotes the identifier with `quotename(@DatabaseName)` and invokes `<DatabaseName>.sys.sp_executesql` with the parameter definition `N'@Output1 nvarchar(max) output, @Output2 nvarchar(max) output'`.

## Parameters and defaults

```text
@DatabaseName sysname = null
@Query nvarchar(max)
@Output1 nvarchar(max) = null output
@Output2 nvarchar(max) = null output
```

- `@DatabaseName`: Target database name on the local SQL Server instance, or `null` to run in the current database.
- `@Query`: Dynamic T-SQL batch to execute. May read or assign `@Output1` and `@Output2`.
- `@Output1`, `@Output2`: Optional input/output `nvarchar(max)` parameters bound into `@Query`.

## Results and side effects

Returns the integer return code from `sys.sp_executesql` and populates `@Output1` and `@Output2` with any values assigned by `@Query`. Any result sets, informational messages, errors, or data/schema changes come directly from `@Query`.

## Transactions, permissions, and limits

The procedure sets `nocount on`, does not set `xact_abort on`, and starts no transaction of its own; `@Query` runs under the caller's existing transaction and session settings.

The caller must have permission to access `@DatabaseName` (when specified) and to execute all statements inside `@Query` in that database context. Only the two fixed parameter names `@Output1` and `@Output2` (both `nvarchar(max) output`) are bound into `@Query`.

## Example

```sql
declare @Out1 nvarchar(max), @Out2 nvarchar(max);
exec z.usp_SyncExecuteSQLWithOutput
	@DatabaseName = N'TargetDB',
	@Query = N'select @Output1 = db_name(), @Output2 = cast(db_id() as nvarchar(20));',
	@Output1 = @Out1 output,
	@Output2 = @Out2 output;
select @Out1 as DatabaseName, @Out2 as DatabaseID;
```

## Dependencies

`sys.sp_executesql` (in the current database or in `@DatabaseName`).
