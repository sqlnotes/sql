# z.usp_ForcePartitionRetentionPolicy

[Partition](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_ForcePartitionRetentionPolicy.sql)

## Purpose and behavior

Applies configured partition maintenance policies from [z.PartitionedTableDataRetention](z.PartitionedTableDataRetention.md) (creating future boundaries with populated-tail recovery and switching out/merging/dropping expired partitions), or previews the generated plan without modifying any objects.

Pass `@PartitionFunctionName` to target a single configured policy, or omit it (`NULL`) to process every policy row in `PartitionFunctionName` order.

Execution loop per partition function (when `@ShowPlan = 0`):

1. Acquires the non-blocking session semaphore `SchemaZ.Partition:<FunctionName>` (shared with [z.usp_CreatePartitionForDateRange](z.usp_CreatePartitionForDateRange.md)).
2. Calls [z.fn_BuildQueryForcePartitionRetentionPolicy](z.fn_BuildQueryForcePartitionRetentionPolicy.md) against current committed metadata using the run's UTC timestamp (`getutcdate()`).
3. Preflights schema-copy compatibility for every affected table and source partition (including `PartitionNumber + 1` on `RANGE RIGHT` expirations) by invoking `z.usp_CopyTableSchema` with `@ShowPlan = 1`.
4. Executes the top (`Ordinal = 1`) atomic action (`ExtendBoundaries` or `ExpireBoundary`), verifies that `sys.partition_functions.fanout` changed (preventing infinite loops if an action makes no progress), and loops to regenerate the plan against committed metadata until no actions remain.
5. Releases the session semaphore and continues to the next configured partition function. If any function failed, throws a combined `50001` error summarizing all failures after finishing the remaining functions.

## Parameters and defaults

```text
@PartitionFunctionName nvarchar(128) = null
@ShowPlan bit = 0
```

- `@PartitionFunctionName`: Optional partition function name matching a row in `z.PartitionedTableDataRetention`. When `NULL`, processes all configured policies. When supplied without a matching policy row, fails (or returns an `Error` preview row when `@ShowPlan = 1`).
- `@ShowPlan`: `0` (default) executes maintenance; `1` returns the planned actions without executing copies or DDL; `NULL` is rejected with error `50000`.

## Results and side effects

- **When `@ShowPlan = 1`**: Returns `(PartitionFunctionName nvarchar(128), Ordinal int, Action varchar(30), TableName nvarchar(517), PartitionNumber int, SQL nvarchar(max))` ordered by `PartitionFunctionName, Ordinal`. Performs metadata checks without acquiring locks, running `z.usp_CopyTableSchema` preflight (so callers can capture output via `INSERT ... EXEC`), or executing DDL. Preserves caller `IMPLICIT_TRANSACTIONS` and `XACT_ABORT` settings.
- **When `@ShowPlan = 0`**: Returns no result set. Permanently deletes expired rows when `ArchivedSwappedPartitions = 0`, or leaves same-schema `<Table>_Partition_YYYYMMDD` (or `_YYYYMMDD_HHMM` for `Minute`/`Hourly`) tables behind when `ArchivedSwappedPartitions = 1`. Each recovery or expired-boundary action commits independently; earlier committed actions are not rolled back if a later action fails.
- **Errors**:
  - `50000`: `@ShowPlan is null`, or called inside a caller transaction or with `IMPLICIT_TRANSACTIONS ON` when `@ShowPlan = 0`.
  - `50001`: No policy exists for `@PartitionFunctionName`, lock unavailable, validation/preflight/DDL error, no boundary progress (`fanout` unchanged), or combined multi-function failure summary (truncated to 2,048 characters).

## Transactions, permissions, and limits

- **Transaction rules**: With `@ShowPlan = 0`, requires `@@trancount = 0` and `IMPLICIT_TRANSACTIONS OFF`. The guard executes under `SET XACT_ABORT ON`, so calling it inside an active caller transaction makes that transaction uncommittable if caught. With `@ShowPlan = 1`, caller transactions and `IMPLICIT_TRANSACTIONS ON` are permitted and restored.
- **Concurrency and deadlock priority**: Serializes per partition function using session semaphore `SchemaZ.Partition:<FunctionName>` (`@LockTimeout = 0`) and sets `DEADLOCK_PRIORITY HIGH`. No blocking session is killed.
- **CHECK constraints and compression**: Preserves per-index, per-partition storage and compression via `z.usp_CopyTableSchema` and preserves trusted/untrusted/disabled CHECK constraint states across switch-back (including SQL Server error `8604` retry). `RANGE RIGHT` expiration rejects adjacent partitions on different filegroups for any index.
- **Permissions**: Requires `SELECT` on `z.PartitionedTableDataRetention`, full catalog visibility, `EXECUTE` on `z.usp_AcquireSemaphore`, `z.usp_ReleaseSemaphore`, and `z.usp_CopyTableSchema`, plus DDL permissions on affected tables, schemas, partition functions, and partition schemes.

## Example

```sql
-- 1. Preview maintenance for the shared generic bigint partition function
exec z.usp_ForcePartitionRetentionPolicy
	@PartitionFunctionName = N'PF_SchemaZPartitionGeneric',
	@ShowPlan = 1;

-- 2. Execute maintenance for a single function
exec z.usp_ForcePartitionRetentionPolicy
	@PartitionFunctionName = N'PF_SchemaZPartitionGeneric';

-- 3. Execute all configured policies
exec z.usp_ForcePartitionRetentionPolicy;
```

## Dependencies

[z.PartitionedTableDataRetention](z.PartitionedTableDataRetention.md), [z.fn_BuildQueryForcePartitionRetentionPolicy](z.fn_BuildQueryForcePartitionRetentionPolicy.md), `z.usp_AcquireSemaphore`, `z.usp_ReleaseSemaphore`, `z.usp_CopyTableSchema`, `sys.partition_functions`, `sys.partition_schemes`, `sys.indexes`.
