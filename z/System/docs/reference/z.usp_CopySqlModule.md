# z.usp_CopySqlModule

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_CopySqlModule.sql)

## Purpose and behavior

Scripts or copies SQL modules from a source database to a target database on the same SQL Server instance using idempotent existence checks without rewriting `sys.sql_modules.definition`.

Copies modules in three phases:

1. **Dependency-ordered views, functions, and procedures**: Uses a Kahn topological sort over `sys.sql_expression_dependencies` (with tie-breaking by type order: functions, indexed views, ordinary views, procedures; then schema and name). Preserves each module's `ANSI_NULLS` and `QUOTED_IDENTIFIER` settings. For non-`dbo` modules whose source definition omitted the schema prefix, transfers the created object from the caller's default schema to the source schema. When `@IncludeIndexedViews = 1`, delegates indexed views to [z.usp_CopyIndexedView](z.usp_CopyIndexedView.md) at their exact topological position so downstream `WITH (NOEXPAND)` callers compile.
2. **Table and view DML triggers**: Emits trigger creation (preserving `ANSI_NULLS` and `QUOTED_IDENTIFIER`), disables any disabled triggers (`PartName = 'Disable DML Trigger'`), and restores `First`/`Last` trigger execution order via `sys.sp_settriggerorder` (`PartName = 'Trigger Order'`).
3. **Database-level DDL triggers** (`parent_class = 0`, included when `@SchemaName` is `null` and `'DDL'` is in `@ObjectTypes`): Emits creation and immediately disables each disabled trigger (`PartName = 'DDL Trigger'`, `'Disable DDL Trigger'`).

CLR modules (`FS`, `FT`, `PC`, `TA`, `AF`), encrypted modules (`WITH ENCRYPTION`), and encrypted/CLR database DDL triggers are skipped with printed notices. Automatically skips schema `cdc` objects when CDC is enabled on `@SourceDatabaseName` and `@SchemaName` is `null`.

## Parameters and defaults

```text
@SourceDatabaseName nvarchar(max) = null
@TargetDatabaseName nvarchar(max) = null
@ObjectTypes nvarchar(100) = null
@SchemaName nvarchar(258) = null
@ObjectName nvarchar(258) = null
@MapFileGroups bit = 1
@IncludeIndexedViews bit = 1
@ExcludeSchemaZ bit = null
@ContinueOnError bit = 1
@ShowPlan tinyint = 0
@PlanJson nvarchar(max) = null output
```

- `@SourceDatabaseName`: Source database on the local instance; `null` defaults to the current database. Resolved via [z.fn_ResolveDatabaseName](z.fn_ResolveDatabaseName.md).
- `@TargetDatabaseName`: Target database on the local instance. Required and must differ from `@SourceDatabaseName` when `@ShowPlan = 0`. Optional in preview modes (`@ShowPlan in (1, 2)`).
- `@ObjectTypes`: Optional comma-separated filter from `V`, `FN`, `IF`, `TF`, `P`, `TR`, `DDL`. `null` or blank includes all seven types. Any unrecognized token raises error `50000`.
- `@SchemaName`, `@ObjectName`: Optional exact-name filters (trimmed; bracketed identifiers are unquoted automatically). When `@SchemaName` is supplied, database-level DDL triggers (`parent_class = 0`) are excluded.
- `@MapFileGroups`: Passed to [z.usp_CopyIndexedView](z.usp_CopyIndexedView.md) when delegating indexed views: `1` (default) passes `'MapByNameWithDefault'`; `0` passes `'UseSourceObjectFileGroup'`.
- `@IncludeIndexedViews`: When `1` (default), includes indexed views in topological order via [z.usp_CopyIndexedView](z.usp_CopyIndexedView.md). When `0`, excludes indexed views (even when `'V'` is selected).
- `@ExcludeSchemaZ`: When `null` (default) and `@SchemaName` is `null`, automatically excludes schema `z` if Schema Z is installed in `@SourceDatabaseName`. Pass `0` to include or `1` to force exclusion.
- `@ContinueOnError`: When `1` (default), catches per-statement execution errors and prints a warning via [z.fn_GetFullErrorMessage](z.fn_GetFullErrorMessage.md) unless `xact_state() = -1`. When `0`, rethrows immediately.
- `@ShowPlan`, `@PlanJson`: `0` = execute; `1` = return `(Ordinal, PartName, Definition)` and populate `@PlanJson`; `2` = populate `@PlanJson` only with zero result sets.

## Results and side effects

- `@ShowPlan = 0`: No result set. Creates missing views, functions, procedures, indexed views, DML triggers, and database DDL triggers in `@TargetDatabaseName`. Prints skip notices for CLR/encrypted modules and warnings on caught errors when `@ContinueOnError = 1`.
- `@ShowPlan = 1`: Returns `Ordinal int`, `PartName varchar(40)` (`'Function'`, `'Indexed View'`, `'Indexed View Index'`, `'Disable Indexed View Index'`, `'View'`, `'Procedure'`, `'DML Trigger'`, `'Disable DML Trigger'`, `'Trigger Order'`, `'DDL Trigger'`, `'Disable DDL Trigger'`), `Definition nvarchar(max)`, and populates `@PlanJson`.
- `@ShowPlan = 2`: No result set; populates `@PlanJson`.

Throws error `50000` for invalid `@ShowPlan`, invalid `@ObjectTypes`, unresolved/offline/inaccessible databases, missing `@TargetDatabaseName` in execution mode, or identical source and target databases.

## Transactions, permissions, and limits

Sets `nocount on` and opens no explicit transaction; each statement commits independently unless called inside an outer transaction.

Requires metadata visibility on `@SourceDatabaseName` and corresponding `CREATE` / `ALTER` permissions in `@TargetDatabaseName`. Underlying schemas, tables, user types, and synonyms referenced by schema-bound objects or triggers must already exist in `@TargetDatabaseName`. Cyclic module dependencies are placed at the final topological level after all acyclic dependencies.

## Example

```sql
exec z.usp_CopySqlModule
	@SourceDatabaseName = N'SourceDB',
	@TargetDatabaseName = N'TargetDB',
	@ObjectTypes = N'V,FN,IF,TF,P',
	@ShowPlan = 1;
```

## Dependencies

[z.fn_ResolveDatabaseName](z.fn_ResolveDatabaseName.md), [z.fn_GetFullErrorMessage](z.fn_GetFullErrorMessage.md), [z.usp_CopyIndexedView](z.usp_CopyIndexedView.md).
