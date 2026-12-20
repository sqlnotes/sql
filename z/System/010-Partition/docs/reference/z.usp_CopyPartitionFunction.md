# z.usp_CopyPartitionFunction

[Partition](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_CopyPartitionFunction.sql)

## Purpose and behavior

Scripts or copies partition functions from a source database to a target database on the same SQL Server instance using idempotent existence checks (`if not exists (...) create partition function ...`).

Preserves `RANGE LEFT` / `RANGE RIGHT`, exact parameter data type (including precision, scale, max length, and schema-qualified user-defined types), and typed boundary values formatted via `z.fn_FormatSqlVariantLiteral`.

When `@FunctionName` is `NULL` and `@ExcludeSchemaZ` is `NULL`, the procedure checks whether Schema Z (`z.Systems`) is installed in `@SourceDatabaseName` and automatically skips unused `PF_SchemaZ*` partition functions (any `PF_SchemaZ%` function not referenced by a non-Microsoft-shipped user object outside schemas `z`, `sys`, and `INFORMATION_SCHEMA`).

## Parameters and defaults

```text
@SourceDatabaseName nvarchar(max) = null
@TargetDatabaseName nvarchar(max) = null
@FunctionName nvarchar(258) = null
@ExcludeSchemaZ bit = null
@ContinueOnError bit = 1
@ShowPlan tinyint = 0
@PlanJson nvarchar(max) = null output
```

- `@SourceDatabaseName`: Source database on the local instance (`NULL` defaults to the current database).
- `@TargetDatabaseName`: Target database on the local instance. Required and must differ from `@SourceDatabaseName` when `@ShowPlan = 0`; optional when `@ShowPlan in (1, 2)`.
- `@FunctionName`: Optional single partition function name filter (unquoted or bracketed).
- `@ExcludeSchemaZ`: `NULL` (default) auto-skips unused `PF_SchemaZ*` functions when Schema Z is installed in `@SourceDatabaseName` and `@FunctionName` is `NULL`; `1` forces skipping unused `PF_SchemaZ*` functions; `0` includes all matching functions.
- `@ContinueOnError`: When `1` (default), catches per-statement execution errors (as long as `xact_state() <> -1`) and prints warnings; when `0`, rethrows immediately.
- `@ShowPlan`: `0` (default) executes statements in `@TargetDatabaseName`; `1` returns `(Ordinal, PartName, Definition)` and populates `@PlanJson`; `2` populates `@PlanJson` only without returning a result set.
- `@PlanJson`: Optional `OUTPUT` parameter receiving a JSON array (`[{Ordinal, PartName, Definition}, ...]`, or `'[]'` when empty) when `@ShowPlan in (1, 2)`.

## Results and side effects

- **When `@ShowPlan = 1`**: Returns `(Ordinal int, PartName varchar(40), Definition nvarchar(max))` ordered by `Ordinal` (with `PartName = 'Partition Function'`) and populates `@PlanJson`. Executes no DDL.
- **When `@ShowPlan = 2`**: Returns no result set and populates `@PlanJson`. Executes no DDL.
- **When `@ShowPlan = 0`**: Executes each idempotent `CREATE PARTITION FUNCTION` statement in `@TargetDatabaseName` in function-name order. Existing partition functions with the same name in `@TargetDatabaseName` are left unchanged.
- **Errors (`50000`)**: Raised if `@ShowPlan` is not `0`, `1`, or `2`; `@SourceDatabaseName` or `@TargetDatabaseName` does not resolve to an existing online accessible database; or `@ShowPlan = 0` with `@TargetDatabaseName` missing or identical to `@SourceDatabaseName`.

## Transactions, permissions, and limits

- Runs with `SET NOCOUNT ON`. Does not start its own transaction; each statement executes independently in `@TargetDatabaseName`.
- **Same-instance only**: Both databases must reside on the same SQL Server instance.
- **User-defined parameter types**: If a partition function uses a user-defined data type, that type must already exist in `@TargetDatabaseName` before copying.
- **Permissions**: Requires catalog visibility (`VIEW DEFINITION`) in `@SourceDatabaseName`, and `CREATE PARTITION FUNCTION` (or `db_ddladmin`/`db_owner`) in `@TargetDatabaseName` when `@ShowPlan = 0`.

## Example

```sql
-- Preview partition function scripts as a result set
exec z.usp_CopyPartitionFunction
	@SourceDatabaseName = N'AppDB',
	@ShowPlan = 1;

-- Copy all user partition functions from AppDB to AppDB_Copy
exec z.usp_CopyPartitionFunction
	@SourceDatabaseName = N'AppDB',
	@TargetDatabaseName = N'AppDB_Copy';
```

## Dependencies

`z.fn_ResolveDatabaseName`, `z.fn_FormatSqlVariantLiteral`, `z.fn_GetFullErrorMessage`, `sys.sp_executesql`, `sys.partition_functions`, `sys.partition_parameters`, `sys.partition_range_values`, `sys.partition_schemes`, `sys.types`, `sys.indexes`, `sys.objects`.
