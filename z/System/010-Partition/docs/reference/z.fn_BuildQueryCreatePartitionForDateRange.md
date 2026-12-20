# z.fn_BuildQueryCreatePartitionForDateRange

[Partition](../readme.md) | [Reference](readme.md) | [Source](../../modules/1020%20Functions/z.fn_BuildQueryCreatePartitionForDateRange.sql)

## Purpose and behavior

Multi-statement table-valued function that generates the ordered T-SQL statements needed to add missing date-based boundaries to an existing partition function over a requested range, without executing any DDL.

Identify the target partition function either directly via `@PartitionFunctionName` or indirectly via `@ObjectName` (resolving the table's heap or clustered index `index_id in (0, 1)`). Supported partition key types are `date`, `datetime`, `datetime2(n)`, `smalldatetime`, and `bigint` (datetime-encoded System IDs via `z.fn_GenerateZSequenceID`). `date` keys require `'Daily'` or coarser periods.

Both `@DateFrom` and `@DateTo` are aligned to period starts via `z.fn_GetPeriodStart` (with `Weekly` starting Monday in UTC independently of `DATEFIRST`). Both rounded endpoints are included. For each candidate boundary not already present in `sys.partition_range_values`, the function emits:

1. `ALTER PARTITION SCHEME <scheme> NEXT USED <filegroup>;` for every partition scheme bound to the function (in scheme name order).
2. A guarded `ALTER PARTITION FUNCTION <function>() SPLIT RANGE (@ID);` that rechecks `sys.partition_range_values` immediately before splitting.
3. A trailing `ALTER PARTITION SCHEME <scheme> NEXT USED <filegroup>;` for every bound scheme.

## Parameters and defaults

```text
@ObjectName nvarchar(300) = null
@PartitionFunctionName nvarchar(128) = null
@PartitionRangeType varchar(30) = 'Monthly'
@PartitionRangeTypeInterval int = 1
@DateFrom datetime = null
@DateTo datetime = null
@NumberOfPartitions int = 3
@FileGroup nvarchar(128) = null
```

- `@ObjectName`: Optional partitioned table name used to resolve the partition function when `@PartitionFunctionName` is `NULL`.
- `@PartitionFunctionName`: Optional partition function name. Takes precedence over `@ObjectName` when supplied.
- `@PartitionRangeType`: Period unit: `'Minute'`, `'Hourly'`, `'Daily'`, `'Weekly'`, `'Monthly'` (default), or `'Yearly'`.
- `@PartitionRangeTypeInterval`: Positive integer number of periods between boundaries (default `1`).
- `@DateFrom`: Start of the requested range. Defaults to `getutcdate()` when `NULL`.
- `@DateTo`: End of the requested range. When `NULL`, computed from `@DateFrom` plus `@NumberOfPartitions * @PartitionRangeTypeInterval` periods. If `@DateFrom > @DateTo`, the endpoints are normalized so boundaries are generated in ascending order.
- `@NumberOfPartitions`: Interval increment count used when `@DateTo` is `NULL` (default `3`). Positive values extend forward; negative values extend backward. Cannot be `NULL` when `@DateTo` is also `NULL`.
- `@FileGroup`: Writable row filegroup for `NEXT USED`. `NULL`, `'Default'`, and `'[Default]'` resolve to the database default row filegroup.

## Results and side effects

Returns a table with columns `(Ordinal int, SQL nvarchar(max), Date datetime)`:

| Column | Type | Meaning |
| --- | --- | --- |
| `Ordinal` | `int` | 1-based execution order (`identity(1,1)`). |
| `SQL` | `nvarchar(max)` | Generated `ALTER PARTITION SCHEME`, guarded `SPLIT RANGE`, or executable `throw 50000, ...` error statement on validation failure. |
| `Date` | `datetime` | Boundary period start date (`NULL` on validation error rows). |

Selecting from the function is read-only and executes no DDL or error statements. Validation failures (missing partition function, unsupported key type, missing or read-only filegroup, both `@DateTo` and `@NumberOfPartitions` null, invalid `@PartitionRangeType`, sub-day period on a `date` key, or non-positive `@PartitionRangeTypeInterval`) return a single row with `Date = NULL` and executable `throw 50000, ...` text in `SQL`.

## Transactions, permissions, and limits

- **Read-only planning**: Requires `SELECT` on the function and metadata visibility on the target table, partition function, partition schemes, range values, and filegroups.
- **No populated-tail recovery**: Standalone boundary statements split directly and can cause data movement if the target partition is populated. For populated-tail switch-aside recovery without historical backfill, use [z.usp_ForcePartitionRetentionPolicy](z.usp_ForcePartitionRetentionPolicy.md).
- **Arithmetic range**: Keep `@NumberOfPartitions * @PartitionRangeTypeInterval` and resulting dates within SQL Server `dateadd` and partition key type limits.

## Example

```sql
select Ordinal, Date, SQL
from z.fn_BuildQueryCreatePartitionForDateRange
(
	null,
	N'PF_SchemaZPartitionGeneric',
	'Monthly',
	1,
	'2026-11-01',
	'2027-01-01',
	null,
	N'Default'
)
order by Ordinal;
```

## Dependencies

`z.fn_GetPeriodStart`, `z.fn_GenerateZSequenceID`, `sys.indexes`, `sys.partition_schemes`, `sys.partition_functions`, `sys.partition_parameters`, `sys.data_spaces`, `sys.filegroups`, `sys.partition_range_values`.
