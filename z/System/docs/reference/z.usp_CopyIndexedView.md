# z.usp_CopyIndexedView

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_CopyIndexedView.sql)

## Purpose and behavior

Scripts or copies indexed views (views with a non-hypothetical clustered index, `index_id = 1`) from a source database to a target database on the same SQL Server instance using idempotent existence checks. Never creates underlying base tables.

For each matching indexed view (ordered by schema and view name):

1. **Indexed View**: Creates the schema-bound view using its original `sys.sql_modules.definition` with its original `ANSI_NULLS` and `QUOTED_IDENTIFIER` settings. For non-`dbo` views whose source definition omitted the schema prefix, transfers the created view from the caller's default schema to the source schema.
2. **Indexed View Index**: Creates the unique clustered index (`index_id = 1`) first, then any nonclustered indexes (`index_id > 1`), applying the required indexed-view `SET` options (`ANSI_NULLS`, `QUOTED_IDENTIFIER`, `ANSI_PADDING`, `ANSI_WARNINGS`, `ARITHABORT`, `CONCAT_NULL_YIELDS_NULL` ON; `NUMERIC_ROUNDABORT` OFF), index options (`pad_index`, `fillfactor`, `ignore_dup_key`, `allow_row_locks`, `allow_page_locks`, `optimize_for_sequential_key`, `statistics_norecompute`), storage placement, and per-partition or override data compression.
3. **Disable Indexed View Index**: Disables any source indexes with `is_disabled = 1` in descending `index_id` order (nonclustered indexes before the clustered index).

Encrypted indexed views (`WITH ENCRYPTION`) and full-text indexes on indexed views are skipped with printed notices. [z.usp_CopySqlModule](z.usp_CopySqlModule.md) delegates indexed views to this procedure at their topological dependency position when `@IncludeIndexedViews = 1`.

## Parameters and defaults

```text
@SourceDatabaseName nvarchar(max) = null
@TargetDatabaseName nvarchar(max) = null
@SchemaName nvarchar(258) = null
@ViewName nvarchar(258) = null
@FileGroupOrPartitionScheme nvarchar(600) = null
@DataCompression varchar(20) = null
@ExcludeSchemaZ bit = null
@ContinueOnError bit = 1
@ShowPlan tinyint = 0
@PlanJson nvarchar(max) = null output
```

- `@SourceDatabaseName`: Source database on the local instance; `null` defaults to the current database. Resolved via [z.fn_ResolveDatabaseName](z.fn_ResolveDatabaseName.md).
- `@TargetDatabaseName`: Target database on the local instance. Required and must differ from `@SourceDatabaseName` when `@ShowPlan = 0`. Optional in preview modes (`@ShowPlan in (1, 2)`).
- `@SchemaName`, `@ViewName`: Optional exact-name filters (trimmed; bracketed identifiers are unquoted automatically).
- `@FileGroupOrPartitionScheme`: Storage placement mode (spaces ignored for keyword matching):
  - `null` or `'MapByNameWithDefault'` (default): Maps source default filegroup to target default filegroup, validates and maps non-default `ROWS` filegroups by name in `@TargetDatabaseName`, and preserves partition schemes and per-partition compression.
  - `'UseSourceObjectFileGroup'`: Uses each source index's filegroup or partition scheme name verbatim (preserving per-partition compression on partitioned indexes).
  - `'UseDefaultDatabaseFileGroup'`: Places all indexes on the target database's default filegroup.
  - `<FileGroupName>`: Places all indexes on the specified writable `ROWS` filegroup in `@TargetDatabaseName`.
  - `<PartitionScheme>(<Column>)`: Places all indexes on the specified writable target partition scheme and view column; preserves per-partition compression when the target scheme's `fanout` matches the source scheme's `fanout`.
- `@DataCompression`: Optional override: `'NONE'`, `'ROW'`, or `'PAGE'`. When `null`, inherits per-partition compression (for matching partitioned placement) or partition 1 compression.
- `@ExcludeSchemaZ`: When `null` (default) and `@SchemaName` is `null`, automatically excludes schema `z` if Schema Z is installed in `@SourceDatabaseName`. Pass `0` to include or `1` to force exclusion.
- `@ContinueOnError`: When `1` (default), catches per-statement execution errors and prints a warning via [z.fn_GetFullErrorMessage](z.fn_GetFullErrorMessage.md) unless `xact_state() = -1`. When `0`, rethrows immediately.
- `@ShowPlan`, `@PlanJson`: `0` = execute; `1` = return `(Ordinal, PartName, Definition)` and populate `@PlanJson`; `2` = populate `@PlanJson` only with zero result sets.

## Results and side effects

- `@ShowPlan = 0`: No result set. Creates missing indexed views and their indexes in `@TargetDatabaseName`. Prints skip notices for encrypted views / full-text indexes and warnings on caught errors when `@ContinueOnError = 1`.
- `@ShowPlan = 1`: Returns `Ordinal int`, `PartName varchar(40)` (`'Indexed View'`, `'Indexed View Index'`, `'Disable Indexed View Index'`), `Definition nvarchar(max)`, and populates `@PlanJson`.
- `@ShowPlan = 2`: No result set; populates `@PlanJson`.

Throws error `50000` for invalid `@ShowPlan`, invalid `@DataCompression`, unresolved/offline/inaccessible databases, missing `@TargetDatabaseName` in execution mode, identical source and target databases, invalid/missing/read-only target filegroups or partition schemes, or a missing partition column on any selected indexed view.

## Transactions, permissions, and limits

Sets `nocount on` and opens no explicit transaction; each statement commits independently unless called inside an outer transaction.

Requires metadata visibility on `@SourceDatabaseName` and `CREATE VIEW` / `ALTER` permissions on target schemas and views in `@TargetDatabaseName`. All referenced base tables and schemas must already exist in `@TargetDatabaseName`.

## Example

```sql
exec z.usp_CopyIndexedView
	@SourceDatabaseName = N'SourceDB',
	@TargetDatabaseName = N'TargetDB',
	@SchemaName = N'dbo',
	@FileGroupOrPartitionScheme = N'MapByNameWithDefault',
	@ShowPlan = 1;
```

## Dependencies

[z.fn_ResolveDatabaseName](z.fn_ResolveDatabaseName.md), [z.fn_GetFullErrorMessage](z.fn_GetFullErrorMessage.md).
