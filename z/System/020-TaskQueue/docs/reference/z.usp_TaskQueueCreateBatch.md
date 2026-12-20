# z.usp_TaskQueueCreateBatch

[TaskQueue](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_TaskQueueCreateBatch.sql)

## Purpose and behavior

Creates a new `Draft` batch row in [z.TaskQueueBatch](z.TaskQueueBatch.md) without starting execution.

When `@BatchID` is `NULL`, allocates a datetime-encoded `bigint` identifier from `z.SeqGeneralID` via `z.fn_GenerateZSequenceID(null, @SequenceValue)` and returns it through `@BatchID OUTPUT`. A non-null `@BatchID` is preserved as supplied. `ExecutionID`, `Status` (`'Draft'`), and `CreatedAtUTC` are populated by table defaults.

## Parameters and defaults

```text
@BatchID bigint = null output
@BatchName nvarchar(128)
@Description nvarchar(max) = null
@MaxConcurrentWorkers int = 0
@BatchType nvarchar(50) = N'Unclassified'
```

- `@BatchID`: Input/output batch identifier. Pass `NULL` with `OUTPUT` to generate a time-prefixed `bigint` ID, or supply an explicit unused `bigint`.
- `@BatchName`: Required unique nonblank batch name (`CK_z_TaskQueueBatch_BatchName`, `UQ_z_TaskQueueBatch_BatchName`).
- `@Description`: Optional batch description.
- `@MaxConcurrentWorkers`: Maximum concurrent worker slots (`>= 0`, default `0`). Must be `> 0` before executing the batch.
- `@BatchType`: Optional classification string (default `N'Unclassified'`).

## Results and side effects

No result set.

- Inserts one row into `z.TaskQueueBatch` under audit action `'Create'` with a fresh `ActionID`, then clears `z.TaskQueue.Action` and `z.TaskQueue.ActionID` on both success and error.
- Raises standard SQL Server constraint errors on duplicate `BatchID`, duplicate or blank `BatchName`, or negative `@MaxConcurrentWorkers`.

## Transactions, permissions, and limits

- **Caller transaction participation**: Sets `nocount on` only; does not begin, commit, or roll back transactions or alter transaction session settings.
- **Locking**: Calls [z.usp_TaskQueueLockBatchForChange](z.usp_TaskQueueLockBatchForChange.md), which acquires the transaction-scoped batch semaphore when `@@trancount > 0` and is a no-op in autocommit mode. Wrap `CreateBatch` and `AddTask` calls in an explicit transaction to publish the batch definition atomically and avoid concurrent ID collisions.
- **Permissions**: Requires `EXECUTE` on `z.usp_TaskQueueCreateBatch` (and underlying helpers), `UPDATE` on `z.SeqGeneralID`, and `INSERT` on `z.TaskQueueBatch` (plus `INSERT` on `z.TaskQueueLog` via `z.TRI_TaskQueueBatch`).

## Example

```sql
declare @BatchID bigint;
exec z.usp_TaskQueueCreateBatch
	@BatchID = @BatchID output,
	@BatchName = N'Daily Billing 2026-01-15',
	@BatchType = N'Billing',
	@MaxConcurrentWorkers = 4;
```

## Dependencies

`z.TaskQueueBatch`, `z.SeqGeneralID`, `z.fn_GenerateZSequenceID`, `z.usp_TaskQueueLockBatchForChange`, `z.usp_TaskQueueSetAction`.
