# z.v_PartitionedIndexes

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1020%20Views/z.v_PartitionedIndexes.sql)

## Purpose and behavior

Exposes one row per partition of every partitioned heap or index in the current database, including partition row counts, partitioning column name, partition scheme and destination filegroup, partition function metadata, boundary value and decoded `datetime2(7)` date, total partition count (`fanout`), and per-partition compression.

## Columns and defaults

| Column | Source / derivation |
| --- | --- |
| ObjectID | `p.object_id` |
| SchemaName | `object_schema_name(p.object_id)` |
| ObjectName | `object_name(p.object_id)` (there is no separate `TableName` alias) |
| IndexID | `p.index_id` |
| IndexName | `i.name` (NULL for heaps) |
| PartitionNumber | `p.partition_number` |
| Rows | `p.rows` |
| PartitionKeyName | Raw partitioning column name (`col_name(ic.object_id, ic.column_id)`) |
| DataSpaceID | `ps.data_space_id` |
| PartitionSchemeName | `ps.name` |
| FileGroupName | `fg.name` resolved through `sys.destination_data_spaces` (works for empty partitions) |
| PartitionFunctionID | `f1.function_id` |
| PartitionFunctionName | `f1.name` |
| BoundaryValueOnRight | `f1.boundary_value_on_right` (`1` = `RANGE RIGHT`, `0` = `RANGE LEFT`) |
| BoundaryID | `r.boundary_id` joined on `p.partition_number = r.boundary_id + 1` (NULL for partition 1) |
| BoundaryValue | `r.value` (`sql_variant`, NULL for partition 1) |
| BoundaryValueDataType | Partition parameter type name (`datetime2(<scale>)` retains scale; available even before boundaries exist) |
| BoundaryDateValue | `datetime2(7)` decoded from `BoundaryValue` via [z.fn_SqlVariantToDateTime](z.fn_SqlVariantToDateTime.md) for `bigint` boundaries (`system_type_id = 127`), or `try_convert(datetime2(7), r.value)` for other types |
| TotalPartitions | `f1.fanout` |
| DataCompression | Per-partition `p.data_compression_desc` (`NONE`, `ROW`, `PAGE`, `COLUMNSTORE`, or `COLUMNSTORE_ARCHIVE`) |
| PartitionKey | Raw partitioning column name, matching `PartitionKeyName` |

## Constraints and operational limits

- Read-only projection over SQL Server catalogs; opens no transactions. Caller metadata visibility governs completeness.
- Associates `BoundaryID` with `PartitionNumber - 1` regardless of `RANGE LEFT` vs `RANGE RIGHT`; partition 1 always has `BoundaryID = NULL` and `BoundaryValue = NULL`.
- Filegroups resolve through `sys.destination_data_spaces`, so empty partitions without allocated pages still report their mapped filegroup.
- Raw name columns (`SchemaName`, `ObjectName`, `IndexName`, `PartitionKeyName`, `PartitionKey`, `PartitionSchemeName`, `FileGroupName`, `PartitionFunctionName`) retain unquoted catalog values; apply `quotename()` before interpolating them into generated SQL.
- Do not infer exact `ALTER TABLE ... SWITCH` eligibility from this view alone; constraints, indexed views, and other engine restrictions still apply.

## Example

```sql
select SchemaName, ObjectName, IndexName, PartitionNumber, Rows, FileGroupName, BoundaryValue, BoundaryDateValue, DataCompression
from z.v_PartitionedIndexes
where SchemaName = N'dbo' and ObjectName = N'Events' and IndexID in (0, 1)
order by PartitionNumber;
```

## Dependencies

[z.fn_SqlVariantToDateTime](z.fn_SqlVariantToDateTime.md) and SQL Server catalog views `sys.partitions`, `sys.indexes`, `sys.index_columns`, `sys.partition_schemes`, `sys.partition_functions`, `sys.partition_parameters`, `sys.destination_data_spaces`, `sys.filegroups`, `sys.partition_range_values`.
