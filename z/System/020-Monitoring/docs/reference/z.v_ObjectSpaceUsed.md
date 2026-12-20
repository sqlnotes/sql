# z.v_ObjectSpaceUsed

[Monitoring](../readme.md) | [Reference](readme.md) | [Source](../../modules/1020%20Views/z.v_ObjectSpaceUsed.sql)

## Purpose and behavior

Aggregates row counts and reserved, data, index, and unused space (in KB, using 8 KB per page) per database object in the current database. Use it to rank tables by total footprint or separate data size from nonclustered index overhead.

## Columns and defaults

| Column | Meaning |
| --- | --- |
| ObjectID | Object ID from `sys.dm_db_partition_stats` |
| SchemaName | Object schema name (`object_schema_name`) |
| TableName | Object name (`object_name`) |
| RowCount | Sum of `row_count` across heap or clustered index partitions (`index_id < 2`) |
| ReservedKB | Total reserved space in KB (including XML index and full-text freelist internal tables) |
| DataKB | Data space in KB (in-row data plus LOB and row-overflow used pages) |
| IndexSize | Index space in KB (`used - data`, floored at `0`) |
| Unused | Unused reserved space in KB (`reserved - used`, floored at `0`) |

## Constraints and operational limits

- **Included and excluded objects**: Memory-optimized tables (`sys.tables.is_memory_optimized = 1`) are excluded. Internal tables with `internal_type in (202, 204)` (XML index and full-text freelist internal tables) are rolled into their parent object's reserved and used space.
- **Units**: All size columns (`ReservedKB`, `DataKB`, `IndexSize`, `Unused`) are in KB (`8 KB` per page).
- **Permissions**: Standard database DMV and metadata visibility rules apply.

## Example

```sql
select top (20) SchemaName, TableName, [RowCount], ReservedKB, DataKB, IndexSize, Unused
from z.v_ObjectSpaceUsed
order by ReservedKB desc;
```

## Dependencies

`sys.dm_db_partition_stats`, `sys.tables`, `sys.internal_tables`.
