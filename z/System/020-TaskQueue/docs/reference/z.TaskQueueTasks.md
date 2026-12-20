# z.TaskQueueTasks

[TaskQueue](../readme.md) | [Reference](readme.md) | [Source](../../baseline/2020%20Tables/z.TaskQueueTasks.sql) | [Migration 0.0.1 (Executor)](../../versions/0.0.1/z.TaskQueueTasks.Executor.sql) | [Migration 0.0.1 (ExecutionIndexes)](../../versions/0.0.1/z.TaskQueueTasks.ExecutionIndexes.sql)

## Purpose and behavior

Stores the individual tasks belonging to a [z.TaskQueueBatch](z.TaskQueueBatch.md), including each task's executor procedure name, opaque payload, `SortOrder` execution group, completion condition, retry policy, live worker claim ownership, diagnostics, and indexed computed `CompletionState`. Stored on `[Default]` with `ROW` compression.

Tasks are added while the batch is `Draft` via [z.usp_TaskQueueAddTask](z.usp_TaskQueueAddTask.md), claimed and updated by [z.usp_TaskQueueExecuteBatchWorker](z.usp_TaskQueueExecuteBatchWorker.md), and reset by [z.usp_TaskQueueRestartBatch](z.usp_TaskQueueRestartBatch.md).

## Columns and defaults

| Column | Type | Required | Default and meaning |
| --- | --- | --- | --- |
| BatchID | bigint | Yes | Owning batch in `z.TaskQueueBatch`; leading key of `PK_z_TaskQueueTasks` |
| TaskID | int | Yes | Per-batch task identifier; second key of `PK_z_TaskQueueTasks` |
| TaskName | nvarchar(128) | Yes | Display name (nonblank; `z.usp_TaskQueueAddTask` defaults `NULL` to `N'Task - <TaskID>'`; duplicates allowed) |
| Description | nvarchar(max) | No | Optional task description |
| ExecutorProcedure | nvarchar(300) | Yes | Stored procedure name invoked by workers (nonblank; schema-qualify as needed) |
| Parameters | nvarchar(max) | No | Opaque text passed unchanged to the executor's `@Parameters nvarchar(max)` argument |
| SortOrder | bigint | Yes | Execution stage; equal values can run concurrently while higher values wait for earlier groups to satisfy `CompletionCondition` |
| CompletionCondition | varchar(16) | Yes | `'Succeeded'` (`DF_z_TaskQueueTasks_CompletionCondition`); `'Succeeded'`, `'Failed'`, or `'Finished'` |
| Status | varchar(16) | Yes | `'Pending'` (`DF_z_TaskQueueTasks_Status`); `'Pending'`, `'Running'`, `'Succeeded'`, or `'Failed'` |
| MaxRetries | int | Yes | `0` (`DF_z_TaskQueueTasks_MaxRetries`); retries allowed **after** the initial attempt (`>= 0`) |
| RetryIntervalSecond | int | Yes | `60` (`DF_z_TaskQueueTasks_RetryIntervalSecond`); delay in seconds before retrying a failed attempt (`>= 0`; minimum effective delay is `1` second) |
| AttemptsStarted | int | Yes | `0` (`DF_z_TaskQueueTasks_AttemptsStarted`); number of attempts claimed so far (`>= 0`). A `Failed` row at `2147483647` is terminal |
| AvailableAtUTC | datetime2(7) | Yes | `sysutcdatetime()` (`DF_z_TaskQueueTasks_AvailableAtUTC`); earliest UTC time the task can be claimed or retried |
| ClaimToken | uniqueidentifier | No | Per-attempt claim token set when a worker starts the attempt and checked when recording completion |
| WorkerSessionID | smallint | No | `@@spid` of the worker currently executing the attempt |
| WorkerLoginTime | datetime | No | `sys.dm_exec_sessions.login_time` of the worker currently executing the attempt |
| CreatedAtUTC | datetime2(7) | Yes | `sysutcdatetime()` (`DF_z_TaskQueueTasks_CreatedAtUTC`); UTC creation timestamp |
| StartedAtUTC | datetime2(7) | No | UTC timestamp when the latest attempt was claimed |
| FinishedAtUTC | datetime2(7) | No | UTC timestamp when the latest attempt finished or was recovered |
| LastErrorNumber | int | No | SQL error number from the latest failed attempt (cleared on success or restart) |
| LastErrorMessage | nvarchar(4000) | No | Full error text from the latest failed attempt (cleared on success or restart) |
| CompletionState | tinyint (computed) | Yes | Deterministic non-persisted indexed computed column: `0` = unresolved, `1` = terminal unmet, `2` = satisfied |

## Constraints and operational limits

- **Primary key and foreign key**:
  - `PK_z_TaskQueueTasks` clustered on `(BatchID, TaskID)` (`ROW` compression).
  - `FK_z_TaskQueueTasks_Batch` references `z.TaskQueueBatch(BatchID)`.
- **Nonclustered indexes**:
  - `IX_z_TaskQueueTasks_BatchID_Status_SortOrder_AvailableAtUTC` on `(BatchID, Status, SortOrder, AvailableAtUTC)` (`ROW` compression).
  - `IX_z_TaskQueueTasks_BatchID_CompletionState_SortOrder_TaskID` on `(BatchID, CompletionState, SortOrder, TaskID)` including `(Status, AvailableAtUTC, AttemptsStarted, MaxRetries, RetryIntervalSecond, CompletionCondition)` (`ROW` compression).
  - `IX_z_TaskQueueTasks_BatchID_TaskID` filtered on `(BatchID, TaskID) where Status = 'Running'` (`ROW` compression) for recovery and running-task lookups.
- **Check constraints**:
  - `CK_z_TaskQueueTasks_TaskName`: `len(trim(TaskName)) > 0`.
  - `CK_z_TaskQueueTasks_ExecutorProcedure`: `len(trim(ExecutorProcedure)) > 0`.
  - `CK_z_TaskQueueTasks_CompletionCondition`: `CompletionCondition in ('Succeeded', 'Failed', 'Finished')`.
  - `CK_z_TaskQueueTasks_Status`: `Status in ('Pending', 'Running', 'Succeeded', 'Failed')`.
  - `CK_z_TaskQueueTasks_MaxRetries`: `MaxRetries >= 0`.
  - `CK_z_TaskQueueTasks_RetryIntervalSecond`: `RetryIntervalSecond >= 0`.
  - `CK_z_TaskQueueTasks_AttemptsStarted`: `AttemptsStarted >= 0`.
- **Required `SET` options for writes**: Because `CompletionState` is an indexed computed column and `IX_z_TaskQueueTasks_BatchID_TaskID` is filtered, any `INSERT`, `UPDATE`, or `DELETE` requires `ANSI_NULLS`, `ANSI_PADDING`, `ANSI_WARNINGS`, `ARITHABORT`, `CONCAT_NULL_YIELDS_NULL`, and `QUOTED_IDENTIFIER` `ON`, with `NUMERIC_ROUNDABORT OFF`.
- **Auditing**: [z.TRI_TaskQueueTasks](z.TRI_TaskQueueTasks.md) records every committed row change into [z.TaskQueueLog](z.TaskQueueLog.md), excluding `CompletionState` from the JSON images.
- **Upgrade migrations (`0.0.1`)**:
  - [z.TaskQueueTasks.Executor.sql](../../versions/0.0.1/z.TaskQueueTasks.Executor.sql) converts an empty legacy `TaskBody` table to `ExecutorProcedure nvarchar(300) not null` and nullable `Parameters nvarchar(max)` (rejects populated legacy `TaskBody` tables for explicit migration).
  - [z.TaskQueueTasks.ExecutionIndexes.sql](../../versions/0.0.1/z.TaskQueueTasks.ExecutionIndexes.sql) migrates retired `Blocked`/`NeedsReview` statuses, updates `CK_z_TaskQueueTasks_Status` and `CompletionState`, and preserves/creates supported execution indexes.

## Dependencies

`z.TaskQueueBatch`. Referenced by `z.v_TaskQueuePendingTasks`, `z.v_TaskQueueRunningTasks`, `z.TRI_TaskQueueTasks`, `z.usp_TaskQueueAddTask`, `z.usp_TaskQueueResumeBatch`, `z.usp_TaskQueueRestartBatch`, and `z.usp_TaskQueueExecuteBatchWorker`.
