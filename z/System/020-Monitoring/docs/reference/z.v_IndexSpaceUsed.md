# z.v_IndexSpaceUsed

[Monitoring](../readme.md) | [Reference](readme.md) | [Source](../../modules/1020%20Views/z.v_IndexSpaceUsed.sql)

## Purpose and behavior

Reports row counts and used, reserved, free, in-row, LOB, and row-overflow space for each index partition in the current database. Use it to compare index sizes, identify unused reserved allocation, or inspect per-partition storage breakdown.

## Columns and defaults

| Column | Meaning |
| --- | --- |
| PartitionID, ObjectID, SchemaName, ObjectName, IndexID, IndexName, PartitionNumber | Partition, object, and index identifiers (`IndexName` is `NULL` for heaps) |
| RowCount | Row count for the index partition (`sys.dm_db_partition_stats.row_count`) |
| UsedPageCount, UsedSpaceKB | Total used pages and size in KB (`used_page_count * 8`) |
| ReservedPageCount, ReservedSpaceKB | Total reserved pages and size in KB (`reserved_page_count * 8`) |
| FreePageCount, FreeSpaceKB | Unused reserved pages (`reserved - used`) and size in KB (`* 8`) |
| InRowDataPageCount, InRowDataSpaceKB | In-row data pages and size in KB (`* 8`) |
| InRowUsedPageCount, InRowUsedSpaceKB | In-row used pages and size in KB (`* 8`) |
| InRowReservedPageCount, InRowReservedSpaceKB | In-row reserved pages and size in KB (`* 8`) |
| LOBUsedPageCount, LOBUsedSpaceKB | LOB used pages and size in KB (`* 8`) |
| LOBReservedPageCount, LOBReservedSpaceKB | LOB reserved pages and size in KB (`* 8`) |
| RowOverflowUsedPageCount, RowOverflowUsedSpaceKB | Row-overflow used pages and size in KB (`* 8`) |
| RowOverflowReservedPageCount, RowOverflowReservedSpaceKB | Row-overflow reserved pages and size in KB (`* 8`) |
| Rows, SpaceUsedMB, SpaceReservedMB, FreeSpaceMB | Compatibility columns preserving the retired index-space interface (`Rows` duplicates `RowCount`; the MB columns use `pages * 8.192 / 1024`) |

## Constraints and operational limits

- **Exact vs. compatibility units**: Use the page-count or `*KB` columns (`8 KB` per page) for exact binary KB/MB calculations. The appended `SpaceUsedMB`, `SpaceReservedMB`, and `FreeSpaceMB` compatibility columns retain the original `8.192 / 1024` (decimal MB) expression.
- **Permissions**: Standard database DMV and metadata visibility rules apply (`VIEW DATABASE STATE` or `VIEW DATABASE PERFORMANCE STATE`, plus object metadata visibility).

## Example

```sql
select top (20) SchemaName, ObjectName, IndexName, PartitionNumber, [RowCount], UsedSpaceKB, ReservedSpaceKB, FreeSpaceKB
from z.v_IndexSpaceUsed
order by ReservedSpaceKB desc;
```

## Dependencies

`sys.dm_db_partition_stats`, `sys.indexes`.
