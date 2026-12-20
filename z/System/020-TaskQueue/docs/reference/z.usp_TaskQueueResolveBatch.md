# z.usp_TaskQueueResolveBatch

[TaskQueue](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_TaskQueueResolveBatch.sql)

## Purpose and behavior

Resolves both `@BatchID` and `@BatchName` for an existing row in [z.TaskQueueBatch](z.TaskQueueBatch.md) from a single lookup.

When `@BatchID` is supplied (non-null), the lookup matches strictly by `BatchID` and ignores `@BatchName`—even if the supplied `@BatchID` does not exist. When `@BatchID` is `NULL`, the lookup matches by `BatchName`. Both stored values are returned through the optional `OUTPUT` parameters.

## Parameters and defaults

```text
@BatchID bigint = null output
@BatchName nvarchar(128) = null output
```

- `@BatchID`: Optional batch ID input/output. Takes precedence over `@BatchName` whenever non-null.
- `@BatchName`: Optional batch name input/output. Used only when `@BatchID` is `NULL`.

## Results and side effects

No result set. Pure read lookup with no table modifications.

- Throws error `50000` (`'Supply BatchID or BatchName.'`) if both parameters are `NULL`.
- Throws error `50000` (`'The specified TaskQueue batch does not exist.'`) if no matching row is found.

## Transactions, permissions, and limits

- Sets `nocount on` only; participates in the caller's transaction if one is active and acquires no semaphores.
- Requires `EXECUTE` on `z.usp_TaskQueueResolveBatch` and `SELECT` on `z.TaskQueueBatch`.

## Example

```sql
declare @BatchID bigint, @BatchName nvarchar(128) = N'Daily Billing 2026-01-15';
exec z.usp_TaskQueueResolveBatch @BatchID = @BatchID output, @BatchName = @BatchName output;
```

## Dependencies

`z.TaskQueueBatch`. Referenced by `z.usp_TaskQueueAddTask`, `z.usp_TaskQueueStartBatch`, `z.usp_TaskQueueStopBatch`, `z.usp_TaskQueueResumeBatch`, `z.usp_TaskQueueRestartBatch`, `z.usp_TaskQueueExecuteBatch`, and `z.usp_TaskQueueExecuteBatchWorker`.
