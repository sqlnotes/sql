# z.usp_CreatePartitionForDateRange

[Partition](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_CreatePartitionForDateRange.sql)

## Purpose and behavior

Previews or executes missing date-range boundary additions for an existing partition function and all partition schemes bound to it.

With `@ShowPlan = 1`, the procedure returns the ordered plan from [z.fn_BuildQueryCreatePartitionForDateRange](z.fn_BuildQueryCreatePartitionForDateRange.md) without acquiring locks or running DDL. With `@ShowPlan = 0` (default), it resolves the partition function, acquires the per-function session semaphore `SchemaZ.Partition:<FunctionName>` (shared with [z.usp_ForcePartitionRetentionPolicy](z.usp_ForcePartitionRetentionPolicy.md)), regenerates the plan under the lock, and executes every statement by `Ordinal` inside a single transaction with `DEADLOCK_PRIORITY HIGH`.

This standalone procedure leaves existing boundaries untouched and does not expire data or perform populated-tail switch-aside recovery.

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
@ShowPlan bit = 0
```

- `@ObjectName`: Optional partitioned table name used to resolve the partition function when `@PartitionFunctionName` is `NULL`.
- `@PartitionFunctionName`: Optional partition function name. Takes precedence over `@ObjectName` when supplied.
- `@PartitionRangeType`: Period unit: `'Minute'`, `'Hourly'`, `'Daily'`, `'Weekly'`, `'Monthly'` (default), or `'Yearly'`.
- `@PartitionRangeTypeInterval`: Positive integer number of periods between boundaries (default `1`).
- `@DateFrom`: Start of the requested range. Defaults to `getutcdate()` when `NULL`.
- `@DateTo`: End of the requested range. When `NULL`, calculated from `@DateFrom` and `@NumberOfPartitions`. Both rounded endpoints are included.
- `@NumberOfPartitions`: Interval increment count used when `@DateTo` is `NULL` (default `3`; negative values add boundaries backward in time).
- `@FileGroup`: Writable row filegroup for `NEXT USED` (`NULL`, `'Default'`, or `'[Default]'` uses the database default).
- `@ShowPlan`: `0` (default) executes the plan; `1` returns the plan without executing it; `NULL` is rejected with error `50000`.

## Results and side effects

- **When `@ShowPlan = 1`**: Returns `(Ordinal int, Date datetime, SQL nvarchar(max))` ordered by `Ordinal`. Runtime planning errors are caught and returned as a single row with `Ordinal = 0`, `Date = NULL`, and `SQL = 'throw 50001, ...'`. Executes no DDL or generated error statements and preserves caller `IMPLICIT_TRANSACTIONS` and `XACT_ABORT` settings. Supports `INSERT ... EXEC` capture.
- **When `@ShowPlan = 0`**: Returns no result set. Modifies `NEXT USED` filegroups on every bound partition scheme and adds missing boundaries to the partition function inside one transaction. Throws error `50000` if `@ShowPlan is null`, a caller or implicit transaction is active, the partition function cannot be found, the per-function semaphore is held by another session, or any generated validation/DDL statement fails (rolling back the transaction and releasing the semaphore).

## Transactions, permissions, and limits

- **Transaction rules**: With `@ShowPlan = 0`, requires `@@trancount = 0` and `IMPLICIT_TRANSACTIONS OFF`. The guard runs with `SET XACT_ABORT ON`, so invoking it inside an active caller transaction raises error `50000` and marks that caller transaction uncommittable if caught. With `@ShowPlan = 1`, caller transactions and `IMPLICIT_TRANSACTIONS ON` are allowed and preserved.
- **Concurrency and deadlock priority**: Acquires a non-blocking (`@LockTimeout = 0`) session-scoped semaphore `SchemaZ.Partition:<FunctionName>` via `z.usp_AcquireSemaphore` and sets `DEADLOCK_PRIORITY HIGH` for the procedure scope. Manual DDL outside the maintenance procedures still requires external coordination.
- **Populated partitions**: Splitting a populated partition directly can cause SQL Server data movement. Use [z.usp_ForcePartitionRetentionPolicy](z.usp_ForcePartitionRetentionPolicy.md) when you need populated-tail switch-aside recovery.
- **Permissions**: Preview requires `EXECUTE` on the procedure and metadata visibility. Execution additionally requires `ALTER` on the partition function and bound partition schemes, plus `EXECUTE` on `z.usp_AcquireSemaphore` and `z.usp_ReleaseSemaphore`.

## Example

```sql
-- Preview boundaries for a table's partition function
exec z.usp_CreatePartitionForDateRange
	@ObjectName = N'dbo.YourPartitionedTable',
	@PartitionRangeType = 'Monthly',
	@DateFrom = '2026-11-01',
	@DateTo = '2027-01-01',
	@ShowPlan = 1;

-- Execute the boundary additions
exec z.usp_CreatePartitionForDateRange
	@ObjectName = N'dbo.YourPartitionedTable',
	@PartitionRangeType = 'Monthly',
	@DateFrom = '2026-11-01',
	@DateTo = '2027-01-01';
```

## Dependencies

[z.fn_BuildQueryCreatePartitionForDateRange](z.fn_BuildQueryCreatePartitionForDateRange.md), `z.usp_AcquireSemaphore`, `z.usp_ReleaseSemaphore`, `sys.partition_functions`, `sys.partition_schemes`, `sys.indexes`.
