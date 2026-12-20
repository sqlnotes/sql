# z.usp_CopyDefaultConstraint

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_CopyDefaultConstraint.sql)

## Purpose and behavior

Scripts or copies table `DEFAULT` constraints from a source database to a target database on the same SQL Server instance using idempotent existence checks.

For each matching user table default constraint (`is_ms_shipped = 0`, excluding `sys` and `INFORMATION_SCHEMA`), emits an `ALTER TABLE ... ADD CONSTRAINT ... DEFAULT ... FOR ...` statement (`PartName = 'Default Constraint'`) guarded by three checks: target table exists (`U`), constraint name does not exist (`D`), and the target column does not already have a default constraint.

## Parameters and defaults

```text
@SourceDatabaseName nvarchar(max) = null
@TargetDatabaseName nvarchar(max) = null
@SchemaName nvarchar(258) = null
@TableName nvarchar(258) = null
@ExcludeSchemaZ bit = null
@ContinueOnError bit = 1
@ShowPlan tinyint = 0
@PlanJson nvarchar(max) = null output
```

- `@SourceDatabaseName`: Source database on the local instance; `null` defaults to the current database. Resolved via [z.fn_ResolveDatabaseName](z.fn_ResolveDatabaseName.md).
- `@TargetDatabaseName`: Target database on the local instance. Required and must differ from `@SourceDatabaseName` when `@ShowPlan = 0`. Optional in preview modes (`@ShowPlan in (1, 2)`).
- `@SchemaName`, `@TableName`: Optional exact-name filters (trimmed; bracketed identifiers are unquoted automatically).
- `@ExcludeSchemaZ`: When `null` (default) and `@SchemaName` is `null`, automatically excludes schema `z` if Schema Z is installed in `@SourceDatabaseName`. Pass `0` to include schema `z` or `1` to force exclusion.
- `@ContinueOnError`: When `1` (default), catches per-statement execution errors and prints a warning via [z.fn_GetFullErrorMessage](z.fn_GetFullErrorMessage.md) unless `xact_state() = -1`. When `0`, rethrows immediately.
- `@ShowPlan`, `@PlanJson`: `0` = execute; `1` = return `(Ordinal, PartName, Definition)` and populate `@PlanJson`; `2` = populate `@PlanJson` only with zero result sets.

## Results and side effects

- `@ShowPlan = 0`: No result set. Adds missing `DEFAULT` constraints in `@TargetDatabaseName`. Prints warnings on caught errors when `@ContinueOnError = 1`.
- `@ShowPlan = 1`: Returns `Ordinal int`, `PartName varchar(40)`, `Definition nvarchar(max)` ordered by schema, table, and column ID, and populates `@PlanJson`.
- `@ShowPlan = 2`: No result set; populates `@PlanJson`.

Throws error `50000` for invalid `@ShowPlan`, unresolved/offline/inaccessible databases, missing `@TargetDatabaseName` in execution mode, or identical source and target databases.

## Transactions, permissions, and limits

Sets `nocount on` and opens no explicit transaction; each statement commits independently unless called inside an outer transaction.

Requires metadata visibility on `@SourceDatabaseName` and `ALTER` permission on target tables in `@TargetDatabaseName`. Standalone bound defaults (`CREATE DEFAULT` / `sp_bindefault`) are not included in `sys.default_constraints` and are not copied.

## Example

```sql
exec z.usp_CopyDefaultConstraint
	@SourceDatabaseName = N'SourceDB',
	@TargetDatabaseName = N'TargetDB',
	@SchemaName = N'dbo',
	@ShowPlan = 1;
```

## Dependencies

[z.fn_ResolveDatabaseName](z.fn_ResolveDatabaseName.md), [z.fn_GetFullErrorMessage](z.fn_GetFullErrorMessage.md).
