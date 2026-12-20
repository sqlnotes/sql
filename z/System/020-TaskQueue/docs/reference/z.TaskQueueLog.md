# z.TaskQueueLog

[TaskQueue](../readme.md) | [Reference](readme.md) | [Source](../../baseline/2020%20Tables/z.TaskQueueLog.sql)

## Purpose and behavior

Stores partition-managed audit history of every committed change to [z.TaskQueueBatch](z.TaskQueueBatch.md) and [z.TaskQueueTasks](z.TaskQueueTasks.md), as well as diagnostic error and job-lifecycle entries written directly by [z.usp_TaskQueueExecuteBatch](z.usp_TaskQueueExecuteBatch.md) and [z.usp_TaskQueueExecuteBatchWorker](z.usp_TaskQueueExecuteBatchWorker.md).

Stored on `PS_SchemaZPartitionGeneric(LogID)` with `PAGE` compression so the [Partition module](../../../010-Partition/docs/reference/z.usp_ForcePartitionRetentionPolicy.md) manages partition boundaries and retention. Use `z.fn_ZSequenceIDToDatetime(LogID)` to decode the UTC timestamp of any log row to the second.

## Columns and defaults

| Column | Type | Required | Default and meaning |
| --- | --- | --- | --- |
| LogID | bigint | Yes | `datediff_big(second, '19000101', getutcdate()) * 268435456 \| next value for z.SeqGeneralID` (`DF_z_TaskQueueLog_LogID`); clustered primary key and partition key |
| BatchID | bigint | Yes | Logical batch identifier (no foreign key so history survives batch deletion) |
| TaskID | int | No | Logical task identifier (`NULL` for batch-level changes and launcher diagnostics, or when a worker error occurs before selecting a task) |
| ExecutionID | uniqueidentifier | Yes | Batch execution cycle identifier active when the row was logged |
| ActionID | uniqueidentifier | Yes | Correlation identifier grouping changes from one logical operation or task attempt |
| Action | nvarchar(64) | Yes | Operation label: lifecycle/worker action (`Create`, `AddTask`, `Start`, `Stop`, `Resume`, `Restart`, `Reconcile`, `Recover`, `ExecuteTask`), direct DML fallback (`DirectInsert`, `DirectUpdate`, `DirectDelete`), or diagnostic event (`WorkerError`, `WorkerJobStartError`, `WorkerJobRemoved`, `WorkerJobRemoveError`, `WorkerLaunchError`) |
| ChangeType | varchar(6) | Yes | `'Insert'`, `'Update'`, or `'Delete'` (`'Insert'` for diagnostic events) |
| LoginName | nvarchar(128) | Yes | `original_login()` of the session that made the change |
| ApplicationName | nvarchar(128) | No | `app_name()` of the session |
| HostName | nvarchar(128) | No | `host_name()` of the session |
| SessionID | smallint | Yes | `@@spid` of the session |
| BeforeJson | nvarchar(max) | No | JSON object of operational columns before an `Update` or `Delete` (`NULL` on `Insert`); excludes derived `CompletionState` |
| AfterJson | nvarchar(max) | No | JSON object of operational columns after an `Insert` or `Update`, or diagnostic event JSON (`NULL` on `Delete`); excludes derived `CompletionState` |

## Constraints and operational limits

- **Primary key and indexes** (all aligned on `PS_SchemaZPartitionGeneric(LogID)` with `PAGE` compression):
  - `PK_z_TaskQueueLog` clustered on `(LogID)`.
  - `IX_z_TaskQueueLog_BatchID_ExecutionID_LogID` nonclustered on `(BatchID, ExecutionID, LogID)` for tracing one execution cycle.
  - `IX_z_TaskQueueLog_ActionID_LogID` nonclustered on `(ActionID, LogID)` for tracing one operation or task attempt.
- **Check constraints**:
  - `CK_z_TaskQueueLog_ChangeType`: `ChangeType in ('Insert', 'Update', 'Delete')`.
  - `CK_z_TaskQueueLog_BeforeJson`: `BeforeJson is null or isjson(BeforeJson) = 1`.
  - `CK_z_TaskQueueLog_AfterJson`: `AfterJson is null or isjson(AfterJson) = 1`.
- **Transaction visibility**: Trigger entries commit or roll back with the DML transaction that produced them; rolled-back changes leave no history. Diagnostic `WorkerError` entries are written after rolling back any open worker transaction.
- **Diagnostic labels**: `ApplicationName`, `HostName`, and `SESSION_CONTEXT`-supplied `Action`/`ActionID` values are diagnostic metadata rather than security controls.

## Dependencies

`z.SeqGeneralID`, `PS_SchemaZPartitionGeneric`. Written by `z.TRI_TaskQueueBatch`, `z.TRI_TaskQueueTasks`, `z.usp_TaskQueueExecuteBatch`, and `z.usp_TaskQueueExecuteBatchWorker`.
