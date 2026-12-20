# z.usp_CopyUserType

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_CopyUserType.sql)

## Purpose and behavior

Scripts or copies user-defined alias data types and user-defined table types from a source database to a target database on the same SQL Server instance using idempotent `if type_id(...) is null` checks.

Emits alias types (`PartName = 'Alias Type'`) before table types (`PartName = 'Table Type'`) so table types referencing alias types succeed. For user-defined table types, scripts columns (including user-defined column types, XML schema collections, collations, identity seed/increment, `ROWGUIDCOL`, computed columns with `PERSISTED`/`NOT NULL`, nullability, and inline `DEFAULT` expressions), primary keys, unique constraints, inline indexes, and `CHECK` constraints.

CLR assembly user-defined types (`is_assembly_type = 1`) and memory-optimized table types (`is_memory_optimized = 1`) are skipped with printed notices.

## Parameters and defaults

```text
@SourceDatabaseName nvarchar(max) = null
@TargetDatabaseName nvarchar(max) = null
@SchemaName nvarchar(258) = null
@TypeName nvarchar(258) = null
@IncludeAliasTypes bit = 1
@IncludeTableTypes bit = 1
@ExcludeSchemaZ bit = null
@ContinueOnError bit = 1
@ShowPlan tinyint = 0
@PlanJson nvarchar(max) = null output
```

- `@SourceDatabaseName`: Source database on the local instance; `null` defaults to the current database. Resolved via [z.fn_ResolveDatabaseName](z.fn_ResolveDatabaseName.md).
- `@TargetDatabaseName`: Target database on the local instance. Required and must differ from `@SourceDatabaseName` when `@ShowPlan = 0`. Optional in preview modes (`@ShowPlan in (1, 2)`).
- `@SchemaName`, `@TypeName`: Optional exact-name filters (trimmed; bracketed identifiers are unquoted automatically).
- `@IncludeAliasTypes`, `@IncludeTableTypes`: Select whether to copy alias data types and/or user-defined table types (both default to `1`).
- `@ExcludeSchemaZ`: When `null` (default) and `@SchemaName` is `null`, automatically excludes schema `z` if Schema Z is installed in `@SourceDatabaseName`. Pass `0` to include schema `z` or `1` to force exclusion.
- `@ContinueOnError`: When `1` (default), catches per-statement execution errors and prints a warning via [z.fn_GetFullErrorMessage](z.fn_GetFullErrorMessage.md) unless `xact_state() = -1`. When `0`, rethrows immediately.
- `@ShowPlan`, `@PlanJson`: `0` = execute; `1` = return `(Ordinal, PartName, Definition)` and populate `@PlanJson`; `2` = populate `@PlanJson` only with zero result sets.

## Results and side effects

- `@ShowPlan = 0`: No result set. Creates missing alias types and table types in `@TargetDatabaseName`. Prints skip notices for CLR and memory-optimized types and warnings on caught errors when `@ContinueOnError = 1`.
- `@ShowPlan = 1`: Returns `Ordinal int`, `PartName varchar(40)` (`'Alias Type'`, `'Table Type'`), `Definition nvarchar(max)`, and populates `@PlanJson`.
- `@ShowPlan = 2`: No result set; populates `@PlanJson`.

Throws error `50000` for invalid `@ShowPlan`, unresolved/offline/inaccessible databases, missing `@TargetDatabaseName` in execution mode, or identical source and target databases.

## Transactions, permissions, and limits

Sets `nocount on` and opens no explicit transaction; each `CREATE TYPE` statement commits independently unless called inside an outer transaction.

Requires metadata visibility on `@SourceDatabaseName` and `CREATE TYPE` / `ALTER` on target schemas in `@TargetDatabaseName`. Target schemas and any XML schema collections referenced by table-type columns must already exist in `@TargetDatabaseName`.

## Example

```sql
exec z.usp_CopyUserType
	@SourceDatabaseName = N'SourceDB',
	@TargetDatabaseName = N'TargetDB',
	@ShowPlan = 1;
```

## Dependencies

[z.fn_ResolveDatabaseName](z.fn_ResolveDatabaseName.md), [z.fn_GetFullErrorMessage](z.fn_GetFullErrorMessage.md).
