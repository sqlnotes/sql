# z.usp_CopyPartitionScheme

[Partition](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_CopyPartitionScheme.sql)

## Purpose and behavior

Scripts or copies single-filegroup and multi-filegroup partition schemes from a source database to a target database on the same SQL Server instance using idempotent existence checks (`if not exists (...) create partition scheme ...`).

Preserves all active partition destinations (`1..fanout`) and `NEXT USED` slots in `destination_id` order. Filegroup mapping rules:

- Source `DEFAULT` `ROWS` filegroups (`is_default = 1`, `type = 'FG'`) map to the target database's `DEFAULT` `ROWS` filegroup (or remain the source default when `@TargetDatabaseName` is omitted in plan mode).
- Non-default source `ROWS` filegroups map by exact name to writable target `ROWS` filegroups (`type = 'FG'`, `is_read_only = 0`). Missing or read-only target filegroups fail validation with error `50000` before any DDL runs.
- Non-`ROWS` partition schemes (FILESTREAM or memory-optimized filegroups where `fg.type <> 'FG'`) are skipped with an informational `PRINT` message.

When `@SchemeName` is `NULL` and `@ExcludeSchemaZ` is `NULL`, the procedure checks whether Schema Z (`z.Systems`) is installed in `@SourceDatabaseName` and automatically skips unused `PS_SchemaZ*` schemes (not referenced by a non-Microsoft-shipped user object outside schemas `z`, `sys`, and `INFORMATION_SCHEMA`).

## Parameters and defaults

```text
@SourceDatabaseName nvarchar(max) = null
@TargetDatabaseName nvarchar(max) = null
@SchemeName nvarchar(258) = null
@ExcludeSchemaZ bit = null
@ContinueOnError bit = 1
@ShowPlan tinyint = 0
@PlanJson nvarchar(max) = null output
```

- `@SourceDatabaseName`: Source database on the local instance (`NULL` defaults to the current database).
- `@TargetDatabaseName`: Target database on the local instance. Required and must differ from `@SourceDatabaseName` when `@ShowPlan = 0`; optional when `@ShowPlan in (1, 2)` (when supplied in plan mode, target filegroups are still validated and resolved).
- `@SchemeName`: Optional single partition scheme name filter (unquoted or bracketed).
- `@ExcludeSchemaZ`: `NULL` (default) auto-skips unused `PS_SchemaZ*` schemes when Schema Z is installed in `@SourceDatabaseName` and `@SchemeName` is `NULL`; `1` forces skipping unused `PS_SchemaZ*` schemes; `0` includes all matching schemes.
- `@ContinueOnError`: When `1` (default), catches per-statement execution errors (as long as `xact_state() <> -1`) and prints warnings; when `0`, rethrows immediately.
- `@ShowPlan`: `0` (default) executes statements in `@TargetDatabaseName`; `1` returns `(Ordinal, PartName, Definition)` and populates `@PlanJson`; `2` populates `@PlanJson` only without returning a result set.
- `@PlanJson`: Optional `OUTPUT` parameter receiving a JSON array (`[{Ordinal, PartName, Definition}, ...]`, or `'[]'` when empty) when `@ShowPlan in (1, 2)`.

## Results and side effects

- **When `@ShowPlan = 1`**: Returns `(Ordinal int, PartName varchar(40), Definition nvarchar(max))` ordered by `Ordinal` (with `PartName = 'Partition Scheme'`) and populates `@PlanJson`. Executes no DDL.
- **When `@ShowPlan = 2`**: Returns no result set and populates `@PlanJson`. Executes no DDL.
- **When `@ShowPlan = 0`**: Executes each idempotent `CREATE PARTITION SCHEME` statement in `@TargetDatabaseName` in scheme-name order. Existing partition schemes with the same name in `@TargetDatabaseName` are left unchanged.
- **Errors (`50000`)**: Raised if `@ShowPlan` is not `0`, `1`, or `2`; `@SourceDatabaseName` or `@TargetDatabaseName` does not resolve to an existing online accessible database; `@ShowPlan = 0` with `@TargetDatabaseName` missing or identical to `@SourceDatabaseName`; or `@TargetDatabaseName` is missing or has read-only filegroups required by a mapped scheme.

## Transactions, permissions, and limits

- Runs with `SET NOCOUNT ON`. Does not start its own transaction; each statement executes independently in `@TargetDatabaseName`.
- **Ordering dependency**: Run [z.usp_CopyPartitionFunction](z.usp_CopyPartitionFunction.md) before `z.usp_CopyPartitionScheme` so the referenced partition functions already exist in `@TargetDatabaseName`.
- **Same-instance only**: Both databases must reside on the same SQL Server instance.
- **ROWS filegroups only**: FILESTREAM and memory-optimized partition schemes are skipped with a `PRINT` notice.
- **Permissions**: Requires catalog visibility (`VIEW DEFINITION`) in `@SourceDatabaseName` and `@TargetDatabaseName`, plus `CREATE PARTITION SCHEME` (or `db_ddladmin`/`db_owner`) in `@TargetDatabaseName` when `@ShowPlan = 0`.

## Example

```sql
-- 1. Copy partition functions first
exec z.usp_CopyPartitionFunction
	@SourceDatabaseName = N'AppDB',
	@TargetDatabaseName = N'AppDB_Copy';

-- 2. Copy partition schemes
exec z.usp_CopyPartitionScheme
	@SourceDatabaseName = N'AppDB',
	@TargetDatabaseName = N'AppDB_Copy';
```

## Dependencies

`z.fn_ResolveDatabaseName`, `z.fn_GetFullErrorMessage`, `sys.sp_executesql`, `sys.partition_schemes`, `sys.partition_functions`, `sys.destination_data_spaces`, `sys.filegroups`, `sys.indexes`, `sys.objects`.
