# Partition copy

[Partition object reference](readme.md)

Use `z.usp_CopyPartitionFunction` and `z.usp_CopyPartitionScheme` to script or copy partition functions and partition schemes across databases on the same SQL Server instance using idempotent existence checks.

## `z.usp_CopyPartitionFunction`

Source: [z.usp_CopyPartitionFunction.sql](../../modules/1070%20Procedures/z.usp_CopyPartitionFunction.sql)

Scripts or copies partition functions preserving `RANGE LEFT`/`RIGHT`, exact parameter data type, and typed boundary values formatted via `z.fn_FormatSqlVariantLiteral`. Unused `PF_SchemaZ*` functions are skipped automatically when Schema Z is installed in `@SourceDatabaseName` and `@FunctionName` is `null`.

```sql
exec z.usp_CopyPartitionFunction
	@SourceDatabaseName = N'AppDB',
	@TargetDatabaseName = N'AppDB_Copy';
```

### Parameters

| Parameter | Type | Default | Description |
| --- | --- | --- | --- |
| `@SourceDatabaseName` | `nvarchar(max)` | `null` | Source database on the local instance (`null` defaults to current database). |
| `@TargetDatabaseName` | `nvarchar(max)` | `null` | Target database on the local instance (required when `@ShowPlan = 0`; optional when `@ShowPlan in (1, 2)`). |
| `@FunctionName` | `nvarchar(128)` | `null` | Optional single partition function name filter. |
| `@ExcludeSchemaZ` | `bit` | `null` | `null` auto-skips unused `PF_SchemaZ*` when Schema Z is installed in source; `1` forces skip; `0` includes all. |
| `@ContinueOnError` | `bit` | `1` | When `1`, catches per-statement execution errors and prints warnings; when `0`, rethrows immediately. |
| `@ShowPlan` | `tinyint` | `0` | `0` = execute; `1` = return `(Ordinal, PartName, Definition)` and populate `@PlanJson`; `2` = populate `@PlanJson` only. |
| `@PlanJson` | `nvarchar(max)` `output` | `null` | JSON array of planned statements when `@ShowPlan in (1, 2)`. |

## `z.usp_CopyPartitionScheme`

Source: [z.usp_CopyPartitionScheme.sql](../../modules/1070%20Procedures/z.usp_CopyPartitionScheme.sql)

Scripts or copies single-filegroup and multi-filegroup partition schemes, preserving all active partition destinations (`1..fanout`) and `NEXT USED` slots. Source `DEFAULT` filegroups map to target `DEFAULT` filegroups (`is_default = 1`); non-default source `ROWS` filegroups map by exact name to writable target `ROWS` filegroups (`type = 'FG'`, `is_read_only = 0`) and fail validation if missing or read-only.

```sql
exec z.usp_CopyPartitionScheme
	@SourceDatabaseName = N'AppDB',
	@TargetDatabaseName = N'AppDB_Copy';
```

### Parameters

| Parameter | Type | Default | Description |
| --- | --- | --- | --- |
| `@SourceDatabaseName` | `nvarchar(max)` | `null` | Source database on the local instance (`null` defaults to current database). |
| `@TargetDatabaseName` | `nvarchar(max)` | `null` | Target database on the local instance (required when `@ShowPlan = 0`; optional when `@ShowPlan in (1, 2)`). |
| `@SchemeName` | `nvarchar(128)` | `null` | Optional single partition scheme name filter. |
| `@ExcludeSchemaZ` | `bit` | `null` | `null` auto-skips unused `PS_SchemaZ*` when Schema Z is installed in source; `1` forces skip; `0` includes all. |
| `@ContinueOnError` | `bit` | `1` | When `1`, catches per-statement execution errors and prints warnings; when `0`, rethrows immediately. |
| `@ShowPlan` | `tinyint` | `0` | `0` = execute; `1` = return `(Ordinal, PartName, Definition)` and populate `@PlanJson`; `2` = populate `@PlanJson` only. |
| `@PlanJson` | `nvarchar(max)` `output` | `null` | JSON array of planned statements when `@ShowPlan in (1, 2)`. |
