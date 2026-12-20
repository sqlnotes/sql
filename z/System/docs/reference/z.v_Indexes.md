# z.v_Indexes

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1020%20Views/z.v_Indexes.sql)

## Purpose and behavior

Exposes every nonheap index on user tables and views (excluding schema `sys`) in the current database, along with Schema Z expected conventional names, ordered key and included column SQL fragments, filter predicates, storage and partition-key metadata, rowstore compression summary, XML index parent names, and index options.

## Columns and defaults

| Column | Source / derivation |
| --- | --- |
| ObjectID | `i.object_id` |
| IndexID | `i.index_id` |
| SchemaName | `object_schema_name(i.object_id)` |
| ObjectName | `object_name(i.object_id)` |
| IndexName | `i.name` |
| ExpectedIndexName | Conventional name from [z.fn_GetExpectedName](z.fn_GetExpectedName.md) based on index/constraint type (clustered index on a schema-bound view uses `PrimaryKey`) |
| IndexType | `i.type_desc`, or `xml_index_type_description + isnull('_' + secondary_type_desc, '')` for XML indexes |
| IsPrimaryKey | `i.is_primary_key` |
| IsUniqueConstraint | `i.is_unique_constraint` |
| IsUnique | `i.is_unique` |
| IgnoreDuplicatedKey | `i.ignore_dup_key` |
| IndexColumns | Comma-delimited `quotename()` key columns ordered by `key_ordinal` (`nvarchar(max)`) |
| IndexColumnDefinition | Comma-delimited `quotename()` key columns with `asc`/`desc` direction for non-XML indexes (`nvarchar(max)`) |
| IncludedColumns | Comma-delimited `quotename()` included columns ordered by `index_column_id` (`nvarchar(max)`), or NULL when none |
| FilterDefinition | `i.filter_definition` |
| Partition | Data space name (`sys.data_spaces.name`: filegroup or partition scheme) |
| PartitionColumn | Partitioning column formatted as `([ColumnName])`, or NULL if unpartitioned |
| Compression | Rowstore compression summary: `'PAGE'` if any partition uses `PAGE`, else `'ROW'` if any uses `ROW`, else NULL |
| IsPadded | `i.is_padded` |
| FillFactor | `i.fill_factor` |
| IsDisabled | `i.is_disabled` |
| IsHypothetical | `i.is_hypothetical` |
| AllowRowLocks | `i.allow_row_locks` |
| AllowPageLocks | `i.allow_page_locks` |
| OptimizeForSequentialKey | `i.optimize_for_sequential_key` |
| PrimaryXMLIndexName | Parent primary XML index name for secondary XML indexes, otherwise NULL |

## Constraints and operational limits

- Read-only projection over SQL Server catalogs; opens no transactions. Caller metadata visibility governs completeness.
- Excludes heaps (`type_desc = 'HEAP'`), `sys` schema objects, and objects whose `type_desc` is not `'USER_TABLE'` or `'VIEW'`.
- Directly reads `sys.indexes.optimize_for_sequential_key`, which requires the SQL Server 2019 (15.x) minimum baseline.
- SQL fragment columns (`IndexColumns`, `IndexColumnDefinition`, `IncludedColumns`, `PartitionColumn`) use `nvarchar(max)` and already delimit identifiers with `quotename()`, safely handling reserved words, spaces, Unicode, and embedded closing brackets (for example, a partition column named `Key` yields `([Key])`). Raw name columns (`SchemaName`, `ObjectName`, `IndexName`, `Partition`, `PrimaryXMLIndexName`) retain unquoted catalog values.
- `Compression` summarizes only rowstore compression (`ROW` / `PAGE`) across partitions and is not a per-partition map; `NONE`, `COLUMNSTORE`, and `COLUMNSTORE_ARCHIVE` return NULL. Use [z.v_PartitionedIndexes](z.v_PartitionedIndexes.md) for per-partition compression details.

## Example

```sql
select SchemaName, ObjectName, IndexName, ExpectedIndexName, IndexType, IndexColumnDefinition, IncludedColumns, Partition, Compression
from z.v_Indexes
where SchemaName = N'dbo'
order by ObjectName, IndexID;
```

## Dependencies

[z.fn_GetExpectedName](z.fn_GetExpectedName.md) and SQL Server catalog views `sys.indexes`, `sys.data_spaces`, `sys.xml_indexes`, `sys.index_columns`, `sys.partitions`, `sys.objects`.
