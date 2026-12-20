# z.usp_CopyXmlSchemaCollection

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_CopyXmlSchemaCollection.sql)

## Purpose and behavior

Scripts or copies user XML schema collections (`sys.xml_schema_collections`, `xml_collection_id > 1`) from a source database to a target database on the same SQL Server instance using idempotent existence checks.

Reads each collection's XML schema definition via `xml_schema_namespace(schema, name)` and wraps `CREATE XML SCHEMA COLLECTION` in the required `SET` options (`ANSI_NULLS`, `QUOTED_IDENTIFIER`, `ANSI_PADDING`, `ANSI_WARNINGS`, `ARITHABORT`, `CONCAT_NULL_YIELDS_NULL` ON; `NUMERIC_ROUNDABORT` OFF). Collections whose definition is not accessible (`xml_schema_namespace(...) is null`) are skipped with a printed notice.

## Parameters and defaults

```text
@SourceDatabaseName nvarchar(max) = null
@TargetDatabaseName nvarchar(max) = null
@SchemaName nvarchar(258) = null
@CollectionName nvarchar(258) = null
@ExcludeSchemaZ bit = null
@ContinueOnError bit = 1
@ShowPlan tinyint = 0
@PlanJson nvarchar(max) = null output
```

- `@SourceDatabaseName`: Source database on the local instance; `null` defaults to the current database. Resolved via [z.fn_ResolveDatabaseName](z.fn_ResolveDatabaseName.md).
- `@TargetDatabaseName`: Target database on the local instance. Required and must differ from `@SourceDatabaseName` when `@ShowPlan = 0`. Optional in preview modes (`@ShowPlan in (1, 2)`).
- `@SchemaName`, `@CollectionName`: Optional exact-name filters (trimmed; bracketed identifiers are unquoted automatically).
- `@ExcludeSchemaZ`: When `null` (default) and `@SchemaName` is `null`, automatically excludes schema `z` if Schema Z is installed in `@SourceDatabaseName`. Pass `0` to include schema `z` or `1` to force exclusion.
- `@ContinueOnError`: When `1` (default), catches per-statement execution errors and prints a warning via [z.fn_GetFullErrorMessage](z.fn_GetFullErrorMessage.md) unless `xact_state() = -1`. When `0`, rethrows immediately.
- `@ShowPlan`, `@PlanJson`: `0` = execute; `1` = return `(Ordinal, PartName, Definition)` and populate `@PlanJson`; `2` = populate `@PlanJson` only with zero result sets.

## Results and side effects

- `@ShowPlan = 0`: No result set. Creates missing XML schema collections in `@TargetDatabaseName`. Prints skip notices for inaccessible definitions and warnings on caught errors when `@ContinueOnError = 1`.
- `@ShowPlan = 1`: Returns `Ordinal int`, `PartName varchar(40)` (`'XML Schema Collection'`), `Definition nvarchar(max)` ordered by schema and collection name, and populates `@PlanJson`.
- `@ShowPlan = 2`: No result set; populates `@PlanJson`.

Throws error `50000` for invalid `@ShowPlan`, unresolved/offline/inaccessible databases, missing `@TargetDatabaseName` in execution mode, or identical source and target databases.

## Transactions, permissions, and limits

Sets `nocount on` and opens no explicit transaction; each `CREATE XML SCHEMA COLLECTION` statement commits independently unless called inside an outer transaction.

Requires `VIEW DEFINITION` on source XML schema collections in `@SourceDatabaseName` and `CREATE XML SCHEMA COLLECTION` / `ALTER` on target schemas in `@TargetDatabaseName`. Target schemas must already exist.

## Example

```sql
exec z.usp_CopyXmlSchemaCollection
	@SourceDatabaseName = N'SourceDB',
	@TargetDatabaseName = N'TargetDB',
	@ShowPlan = 1;
```

## Dependencies

[z.fn_ResolveDatabaseName](z.fn_ResolveDatabaseName.md), [z.fn_GetFullErrorMessage](z.fn_GetFullErrorMessage.md).
