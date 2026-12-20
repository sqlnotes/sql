# z.usp_CopySynonym

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_CopySynonym.sql)

## Purpose and behavior

Scripts or copies user synonyms (`sys.synonyms`, `is_ms_shipped = 0`) from a source database to a target database on the same SQL Server instance using idempotent `if object_id(..., N'SN') is null` checks, preserving each synonym's `base_object_name` verbatim.

## Parameters and defaults

```text
@SourceDatabaseName nvarchar(max) = null
@TargetDatabaseName nvarchar(max) = null
@SchemaName nvarchar(258) = null
@SynonymName nvarchar(258) = null
@ExcludeSchemaZ bit = null
@ContinueOnError bit = 1
@ShowPlan tinyint = 0
@PlanJson nvarchar(max) = null output
```

- `@SourceDatabaseName`: Source database on the local instance; `null` defaults to the current database. Resolved via [z.fn_ResolveDatabaseName](z.fn_ResolveDatabaseName.md).
- `@TargetDatabaseName`: Target database on the local instance. Required and must differ from `@SourceDatabaseName` when `@ShowPlan = 0`. Optional in preview modes (`@ShowPlan in (1, 2)`).
- `@SchemaName`, `@SynonymName`: Optional exact-name filters (trimmed; bracketed identifiers are unquoted automatically).
- `@ExcludeSchemaZ`: When `null` (default) and `@SchemaName` is `null`, automatically excludes schema `z` if Schema Z is installed in `@SourceDatabaseName`. Pass `0` to include schema `z` or `1` to force exclusion.
- `@ContinueOnError`: When `1` (default), catches per-statement execution errors and prints a warning via [z.fn_GetFullErrorMessage](z.fn_GetFullErrorMessage.md) unless `xact_state() = -1`. When `0`, rethrows immediately.
- `@ShowPlan`, `@PlanJson`: `0` = execute; `1` = return `(Ordinal, PartName, Definition)` and populate `@PlanJson`; `2` = populate `@PlanJson` only with zero result sets.

## Results and side effects

- `@ShowPlan = 0`: No result set. Creates missing user synonyms in `@TargetDatabaseName`. Prints warnings on caught errors when `@ContinueOnError = 1`.
- `@ShowPlan = 1`: Returns `Ordinal int`, `PartName varchar(40)` (`'Synonym'`), `Definition nvarchar(max)` ordered by schema and synonym name, and populates `@PlanJson`.
- `@ShowPlan = 2`: No result set; populates `@PlanJson`.

Throws error `50000` for invalid `@ShowPlan`, unresolved/offline/inaccessible databases, missing `@TargetDatabaseName` in execution mode, or identical source and target databases.

## Transactions, permissions, and limits

Sets `nocount on` and opens no explicit transaction; each `CREATE SYNONYM` statement commits independently unless called inside an outer transaction.

Requires metadata visibility on `@SourceDatabaseName` and `CREATE SYNONYM` / `ALTER` on the target schema in `@TargetDatabaseName`. `base_object_name` is copied verbatim without rewriting cross-database references.

## Example

```sql
exec z.usp_CopySynonym
	@SourceDatabaseName = N'SourceDB',
	@TargetDatabaseName = N'TargetDB',
	@ShowPlan = 1;
```

## Dependencies

[z.fn_ResolveDatabaseName](z.fn_ResolveDatabaseName.md), [z.fn_GetFullErrorMessage](z.fn_GetFullErrorMessage.md).
