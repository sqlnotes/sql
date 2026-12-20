# z.usp_CopyExtendedProperty

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_CopyExtendedProperty.sql)

## Purpose and behavior

Scripts or copies non-system extended properties from a source database to a target database on the same SQL Server instance using [z.fn_FormatSqlVariantLiteral](z.fn_FormatSqlVariantLiteral.md) and idempotent `sys.fn_listextendedproperty` existence checks.

Covers extended properties attached to:

- Database level (excluding `microsoft_database_tools_support`)
- Schemas (`dbo` and user schemas with `schema_id > 4 and < 16384`)
- Top-level objects (tables, views, procedures, functions, synonyms, sequences, and optionally Service Broker queues)
- Child objects (DML triggers and PK/UQ/FK/CHECK/DEFAULT constraints)
- Table, view, and table-valued function columns
- Procedure and function parameters
- Database principals (`principal_id > 4`, excluding fixed roles and `cdc` when CDC is enabled)
- User-defined types and user-defined table type columns (`TYPE_COLUMN`)
- Indexes on tables and views
- User XML schema collections (`xml_collection_id > 1`)
- Partition schemes, filegroups, and partition functions (skipping `PS_SchemaZ%` and `PF_SchemaZ%` when Schema Z is excluded)
- Database-level DDL triggers (unless excluded)

Automatically skips schema `cdc` objects when CDC is enabled on `@SourceDatabaseName`.

## Parameters and defaults

```text
@SourceDatabaseName nvarchar(max) = null
@TargetDatabaseName nvarchar(max) = null
@ExcludeServiceBroker bit = 1
@ExcludeDatabaseDdlTriggers bit = 0
@ExcludeSchemaZ bit = null
@ContinueOnError bit = 1
@ShowPlan tinyint = 0
@PlanJson nvarchar(max) = null output
```

- `@SourceDatabaseName`: Source database on the local instance; `null` defaults to the current database. Resolved via [z.fn_ResolveDatabaseName](z.fn_ResolveDatabaseName.md).
- `@TargetDatabaseName`: Target database on the local instance. Required and must differ from `@SourceDatabaseName` when `@ShowPlan = 0`. Optional in preview modes (`@ShowPlan in (1, 2)`).
- `@ExcludeServiceBroker`: When `1` (default), excludes Service Broker queue (`SQ`) extended properties. Set to `0` to include them.
- `@ExcludeDatabaseDdlTriggers`: When `0` (default), includes extended properties on database-level DDL triggers (`parent_class = 0`). Set to `1` to exclude them.
- `@ExcludeSchemaZ`: When `null` (default), automatically excludes schema `z` objects and `PF_SchemaZ%`/`PS_SchemaZ%` partition objects if Schema Z is installed in `@SourceDatabaseName`. Pass `0` to include or `1` to force exclusion.
- `@ContinueOnError`: When `1` (default), catches per-statement execution errors and prints a warning via [z.fn_GetFullErrorMessage](z.fn_GetFullErrorMessage.md) unless `xact_state() = -1`. When `0`, rethrows immediately.
- `@ShowPlan`, `@PlanJson`: `0` = execute; `1` = return `(Ordinal, PartName, Definition)` and populate `@PlanJson`; `2` = populate `@PlanJson` only with zero result sets.

## Results and side effects

- `@ShowPlan = 0`: No result set. Calls `sys.sp_addextendedproperty` for each missing extended property in `@TargetDatabaseName`. Prints warnings on caught errors when `@ContinueOnError = 1`.
- `@ShowPlan = 1`: Returns `Ordinal int`, `PartName varchar(40)` (`'Extended Property'`), `Definition nvarchar(max)`, and populates `@PlanJson`.
- `@ShowPlan = 2`: No result set; populates `@PlanJson`.

Throws error `50000` for invalid `@ShowPlan`, unresolved/offline/inaccessible databases, missing `@TargetDatabaseName` in execution mode, or identical source and target databases.

## Transactions, permissions, and limits

Sets `nocount on` and opens no explicit transaction; each property addition commits independently unless called inside an outer transaction.

Requires metadata visibility on `@SourceDatabaseName` and `ALTER` permission on the target database/objects in `@TargetDatabaseName`. Target objects must already exist before copying their extended properties; missing target objects raise per-statement errors (logged as warnings when `@ContinueOnError = 1`).

## Example

```sql
exec z.usp_CopyExtendedProperty
	@SourceDatabaseName = N'SourceDB',
	@TargetDatabaseName = N'TargetDB',
	@ShowPlan = 1;
```

## Dependencies

[z.fn_ResolveDatabaseName](z.fn_ResolveDatabaseName.md), [z.fn_FormatSqlVariantLiteral](z.fn_FormatSqlVariantLiteral.md), [z.fn_GetFullErrorMessage](z.fn_GetFullErrorMessage.md).
