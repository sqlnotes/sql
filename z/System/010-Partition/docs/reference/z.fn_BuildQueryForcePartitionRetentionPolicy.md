# z.fn_BuildQueryForcePartitionRetentionPolicy

[Partition](../readme.md) | [Reference](readme.md) | [Source](../../modules/1030%20Functions/z.fn_BuildQueryForceRetentionPolicy.sql)

> Note: The SQL source filename omits `Partition` (`z.fn_BuildQueryForceRetentionPolicy.sql`); the callable SQL object name is `z.fn_BuildQueryForcePartitionRetentionPolicy`.

## Purpose and behavior

Multi-statement table-valued function that builds the ordered atomic T-SQL action plan for future-boundary maintenance (including populated-tail switch-aside recovery) and expired-partition switch-out/merge/drop for a partition function, without reading `z.PartitionedTableDataRetention` or executing any DDL.

Use this function directly when you want a reproducible policy calculation for an explicit `@Today` UTC timestamp; for routine maintenance against saved policies, use [z.usp_ForcePartitionRetentionPolicy](z.usp_ForcePartitionRetentionPolicy.md).

Planning stages:

1. **Validation**: Verifies the partition function exists, the policy arguments are valid (`PartitionRangeType`, positive interval, nonnegative `@ForwardedPartitionCount`, `@PartitionsToKeep >= -1`, non-null `@ArchivedSwappedPartitions`, supported key type, `date` keys limited to `Daily` or coarser, writable row filegroup), no consumer index exists on a table whose base uses a different partition function, and all indexes on every affected table align on the managed function and partition column.
2. **Future boundaries (`Action = 'ExtendBoundaries'`)**: When `@ForwardedPartitionCount > 0`, computes future UTC boundaries starting at the next period after `@Today` (skipping existing boundaries and anything at or below the current maximum boundary). If new boundaries are needed, emits one atomic transactional script that copies each affected table's tail partition schema into `<Table>_Partition_SplitHold`, switches the tail partition out, runs each `NEXT USED` / `SPLIT RANGE` statement (preserving each scheme's original tail filegroup on the first `RANGE LEFT` split), validates range and CHECK constraints before switching held rows back, and drops `_Partition_SplitHold`.
3. **Expired boundaries (`Action = 'ExpireBoundary'`)**: When `@PartitionsToKeep >= 0`, selects existing boundaries at or before the current UTC period start minus `@PartitionsToKeep * @PartitionRangeTypeInterval` periods in descending `boundary_id` order. For each selected boundary, emits one atomic transactional script covering all affected tables: switches the expired partition out to `<Table>_Partition_YYYYMMDD` (adding `_HHMM` for `Minute`/`Hourly`), merges the boundary (on `RANGE RIGHT`, also switching the retained upper partition aside to `<Table>_Partition_MergeHold`, rebuilding empty destination per-index compression, and switching retained rows back), and drops the expired target table when `@ArchivedSwappedPartitions = 0`.

## Parameters and defaults

```text
@PartitionFunctionName nvarchar(128)
@PartitionRangeType varchar(20)
@PartitionRangeTypeInterval int
@ForwardedPartitionCount int
@NextPartitionFileGroup nvarchar(128)
@PartitionsToKeep int
@ArchivedSwappedPartitions bit
@Today datetime = null
```

- `@PartitionFunctionName`: Target partition function name.
- `@PartitionRangeType`: Period unit: `'Minute'`, `'Hourly'`, `'Daily'`, `'Weekly'`, `'Monthly'`, or `'Yearly'`.
- `@PartitionRangeTypeInterval`: Positive integer number of periods between boundaries.
- `@ForwardedPartitionCount`: Nonnegative count of future period boundaries to ensure beyond the current UTC period (`0` adds none).
- `@NextPartitionFileGroup`: Writable row filegroup for future splits (`NULL`, `'Default'`, or `'[Default]'` resolves to the database default row filegroup).
- `@PartitionsToKeep`: Nonnegative cutoff distance in period increments before the current UTC period start, or `-1` to disable expiration. Values below `-1` are rejected.
- `@ArchivedSwappedPartitions`: `1` keeps switched-out expired partition tables in the source schema; `0` drops them inside the transaction; `NULL` is rejected.
- `@Today`: Reference UTC timestamp for period calculations. Defaults to `getutcdate()` when `NULL`.

## Results and side effects

Returns a table with columns `(Ordinal int, Name varchar(300), SQL nvarchar(max), Action varchar(30), TableName nvarchar(517), PartitionNumber int)`:

| Column | Type | Meaning |
| --- | --- | --- |
| `Ordinal` | `int` | 1-based action order (`identity(1,1)`). |
| `Name` | `varchar(300)` | Human-readable label (`'Extend future boundaries'`, `'Partition Swapout boundary <ISO-8601>'`, or `'Error'`). |
| `SQL` | `nvarchar(max)` | Self-contained transactional T-SQL script for the action, or executable `throw 50001, ...` error text when `Action = 'Error'`. |
| `Action` | `varchar(30)` | `'ExtendBoundaries'`, `'ExpireBoundary'`, or `'Error'`. |
| `TableName` | `nvarchar(517)` | Always `NULL` because each action groups all tables sharing the partition function (affected tables appear inside `SQL`). |
| `PartitionNumber` | `int` | Tail partition number (`fanout`) for `ExtendBoundaries`, expired partition number (`boundary_id`) for `ExpireBoundary`, or `NULL` for `Error`. |

Selecting from the function is read-only and executes no copies or DDL. On any validation failure (including identifier-length overflow, pre-existing `_Partition_SplitHold`, `_Partition_MergeHold`, or `_Partition_<Suffix>` tables, duplicate retained table names at the configured precision, or mismatched adjacent filegroups on `RANGE RIGHT`), the function clears prior rows and returns a single `Action = 'Error'` row containing `throw 50001, ...`.

## Transactions, permissions, and limits

- **Generated action contract**: Every generated `ExtendBoundaries` and `ExpireBoundary` script enforces `SET XACT_ABORT ON`, rejects caller or implicit transactions (`@@trancount > 0 or @@options & 2 = 2`), sets `DEADLOCK_PRIORITY HIGH`, runs inside its own `BEGIN TRAN ... COMMIT`, and includes a retry loop for SQL Server CHECK-constraint comparison error `8604` that preserves original trusted, untrusted, and disabled constraint states.
- **Permissions**: Selecting the function requires TVF `SELECT` permission and catalog visibility of the partition function, schemes, destination filegroups, indexes, and CHECK constraints. Executing generated SQL requires table DDL, partition function/scheme DDL, and `EXECUTE` on `z.usp_CopyTableSchema`.
- **Snapshot semantics**: Generated SQL reflects catalog metadata at plan-generation time; [z.usp_ForcePartitionRetentionPolicy](z.usp_ForcePartitionRetentionPolicy.md) regenerates the plan under a per-function semaphore lock after every committed action.

## Example

```sql
select Ordinal, Name, Action, PartitionNumber, SQL
from z.fn_BuildQueryForcePartitionRetentionPolicy
(
	N'PF_SchemaZPartitionGeneric',
	'Monthly',
	1,
	3,
	N'Default',
	2,
	0,
	'2026-10-15T00:00:00'
)
order by Ordinal;
```

## Dependencies

`z.fn_GetPeriodStart`, `z.fn_GenerateZSequenceID`, `z.fn_SqlVariantToDateTime`, [z.fn_BuildQueryCreatePartitionForDateRange](z.fn_BuildQueryCreatePartitionForDateRange.md), `z.usp_CopyTableSchema` (referenced in generated SQL), `sys.partition_functions`, `sys.partition_parameters`, `sys.partition_schemes`, `sys.partition_range_values`, `sys.destination_data_spaces`, `sys.filegroups`, `sys.indexes`, `sys.index_columns`, `sys.partitions`, `sys.check_constraints`.
