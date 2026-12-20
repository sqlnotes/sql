# Using TaskQueue (workflow patterns and examples)

[TaskQueue](readme.md) · [Architecture and limitations](architecture.md) · [Framework reference](reference/readme.md)

TaskQueue separates **batch definition** (`z.usp_TaskQueueCreateBatch`, `z.usp_TaskQueueAddTask`) from **execution** (`z.usp_TaskQueueExecuteBatch` with SQL Server Agent workers, or `z.usp_TaskQueueStartBatch` + `z.usp_TaskQueueExecuteBatchWorker` for direct worker invocation). All examples below run in the coordination database where TaskQueue is installed.

## Pattern 1: Define and execute a batch

This example assumes `dbo.usp_ProcessItem` exists in the coordination database and accepts `@Parameters nvarchar(max)`. Use a unique `@BatchName` for each new batch. Wrap creation and task inserts in one explicit transaction so the definition is published atomically and concurrent `TaskID`/`SortOrder` allocations serialize. Launch after commit on a connection with no open transaction and implicit transactions off.

```sql
declare @BatchID bigint;
begin try
	begin tran;
	exec z.usp_TaskQueueCreateBatch
		@BatchID = @BatchID output,
		@BatchName = N'Process items 101 and 102',
		@MaxConcurrentWorkers = 2;
	exec z.usp_TaskQueueAddTask
		@BatchID = @BatchID,
		@TaskName = N'Item 101',
		@SortOrder = 1,
		@ExecutorProcedure = N'dbo.usp_ProcessItem',
		@Parameters = N'101';
	exec z.usp_TaskQueueAddTask
		@BatchID = @BatchID,
		@TaskName = N'Item 102',
		@SortOrder = 1,
		@ExecutorProcedure = N'dbo.usp_ProcessItem',
		@Parameters = N'102';
	commit;
end try
begin catch
	if @@trancount > 0
		rollback;
	throw;
end catch;

-- Launch with SQL Server Agent workers and wait for them to finish
exec z.usp_TaskQueueExecuteBatch @BatchID = @BatchID;

-- Inspect batch status
select BatchID, Status, StartedAtUTC, FinishedAtUTC, LastErrorMessage
from z.TaskQueueBatch
where BatchID = @BatchID;

-- Inspect individual task outcomes (required to verify business success)
select TaskID, TaskName, Status, AttemptsStarted, CompletionCondition, LastErrorNumber, LastErrorMessage
from z.TaskQueueTasks
where BatchID = @BatchID
order by SortOrder, TaskID;
```

- Both tasks share `SortOrder = 1` and `@MaxConcurrentWorkers = 2`, so two worker jobs can run them concurrently.
- Passing `@BatchID = @BatchID output` with a `NULL` input generates a datetime-encoded `bigint` identifier via `z.SeqGeneralID`.
- Always check the task rows after `z.usp_TaskQueueExecuteBatch` returns: `Status = 'Completed'` means the launcher finished tracking its worker jobs, not that every task succeeded.

## Pattern 2: Multi-stage barriers, completion conditions, and retries

Use `SortOrder` to group tasks into sequential stages. Tasks at the same `SortOrder` can run in parallel; any higher `SortOrder` waits until every task in all earlier groups satisfies its `CompletionCondition`.

| `CompletionCondition` | What permits later `SortOrder` groups to proceed |
| --- | --- |
| `Succeeded` (default) | The task succeeded. A terminal failure blocks higher groups. |
| `Failed` | The task failed with no retries remaining. A successful run blocks higher groups. |
| `Finished` | The task either succeeded or failed with no retries remaining. |

```sql
declare @BatchID bigint;
begin try
	begin tran;
	exec z.usp_TaskQueueCreateBatch
		@BatchID = @BatchID output,
		@BatchName = N'Nightly ETL 2026-01-15',
		@BatchType = N'ETL',
		@MaxConcurrentWorkers = 4;

	-- Stage 1: Extract partitions in parallel with up to 3 retries, 30s apart
	exec z.usp_TaskQueueAddTask
		@BatchID = @BatchID,
		@TaskName = N'Extract North',
		@SortOrder = 10,
		@ExecutorProcedure = N'etl.usp_ExtractRegion',
		@Parameters = N'{"region":"North"}',
		@MaxRetries = 3,
		@RetryIntervalSecond = 30,
		@CompletionCondition = 'Succeeded';

	exec z.usp_TaskQueueAddTask
		@BatchID = @BatchID,
		@TaskName = N'Extract South',
		@SortOrder = 10,
		@ExecutorProcedure = N'etl.usp_ExtractRegion',
		@Parameters = N'{"region":"South"}',
		@MaxRetries = 3,
		@RetryIntervalSecond = 30,
		@CompletionCondition = 'Succeeded';

	-- Stage 1 optional cache warm-up: allow Stage 2 even if it fails
	exec z.usp_TaskQueueAddTask
		@BatchID = @BatchID,
		@TaskName = N'Warm Lookup Cache',
		@SortOrder = 10,
		@ExecutorProcedure = N'etl.usp_WarmCache',
		@MaxRetries = 1,
		@RetryIntervalSecond = 10,
		@CompletionCondition = 'Finished';

	-- Stage 2: Publish summary only after Stage 1 satisfies its completion conditions
	exec z.usp_TaskQueueAddTask
		@BatchID = @BatchID,
		@TaskName = N'Build Daily Summary',
		@SortOrder = 20,
		@ExecutorProcedure = N'etl.usp_BuildDailySummary',
		@Parameters = N'2026-01-15';
	commit;
end try
begin catch
	if @@trancount > 0
		rollback;
	throw;
end catch;

exec z.usp_TaskQueueExecuteBatch @BatchID = @BatchID;
```

- `MaxRetries` counts **additional attempts after the initial attempt** (default `0`). `RetryIntervalSecond` defaults to `60` and enforces a minimum of `1` second (`AddTask` stores a supplied `0` as `1`, and the worker also treats any previously stored `0` as `1`).
- If a task reaches a terminal unmet condition (for example, `CompletionCondition = 'Succeeded'` and all retries fail), other eligible tasks at the **same** `SortOrder` can still finish, while all higher `SortOrder` groups remain blocked and workers exit once the current group cannot make further progress.
- Omitting `@SortOrder` in `z.usp_TaskQueueAddTask` assigns `max(SortOrder) + 1` (starting at `1`), placing each added task in its own sequential stage.

## Pattern 3: Authoring an executor procedure

Every executor procedure must accept a single named `@Parameters nvarchar(max)` parameter. The worker passes the stored `Parameters` text unchanged, including `NULL` and whitespace, and invokes the procedure under `SET XACT_ABORT ON`.

```sql
create or alter procedure dbo.usp_ProcessItem
(
	@Parameters nvarchar(max)
)
as
begin
	set nocount, xact_abort on;

	declare @ItemID int = try_convert(int, @Parameters);
	if @ItemID is null
		throw 50000, 'Expected an integer ItemID in @Parameters.', 1;

	-- Design executors to be idempotent so retries or crash recovery are safe
	merge dbo.ProcessedItems as t
	using (select ItemID = @ItemID) as s
		on t.ItemID = s.ItemID
	when not matched then
		insert (ItemID, ProcessedAtUTC)
		values (s.ItemID, sysutcdatetime());
end;
```

**Executor contract rules**:

- **Signaling failure**: Raise a SQL error (`THROW` or `RAISERROR` with severity `>= 11`). The worker catches the error, rolls back any open executor transaction, records `LastErrorNumber`, `LastErrorMessage`, and the next `AvailableAtUTC`, and continues scheduling. **Procedure return codes are ignored** and do not fail an attempt.
- **Outputs**: Result sets returned by an executor are not captured by TaskQueue (though they can reach a direct caller of `z.usp_TaskQueueExecuteBatchWorker`). Persist any business output in your own tables.
- **Success clears prior errors**: A subsequent successful attempt clears `LastErrorNumber` and `LastErrorMessage`.
- **Idempotency**: A disconnected or crashed worker may already have committed its executor's work before recovery marks the attempt `Failed`. Design retried executors to tolerate repeated execution.
- **Procedure resolution and privileges**: Always schema-qualify `ExecutorProcedure` (and database- or server-qualify when needed; remote calls require linked-server RPC and permissions). Executors execute with the worker's privileges, so restrict write permissions on `z.TaskQueueTasks`.
- **Global temporary executors (`##...`)**: If you use a global temporary procedure, keep its creating connection open for the duration of the batch and database-qualify all object references inside it.

## Pattern 4: Stopping, resuming, and restarting batches

Use the lifecycle procedures to pause work, recover from a stop, or rerun a batch from scratch.

```sql
-- 1. Stop a Ready or Running batch (in-flight tasks finish and record their results;
--    workers stop claiming new tasks)
exec z.usp_TaskQueueStopBatch @BatchName = N'Nightly ETL 2026-01-15';

-- 2. Verify no tasks are still Running before resuming or restarting
select TaskID, TaskName, Status, WorkerSessionID, IsTaskLockHeld
from z.v_TaskQueueRunningTasks
where BatchName = N'Nightly ETL 2026-01-15';

-- 3. Resume a Stopped batch (preserves ExecutionID, progress, and retry times)
--    Reconcile any terminal unmet tasks or Pending tasks with AttemptsStarted > MaxRetries first.
exec z.usp_TaskQueueResumeBatch @BatchName = N'Nightly ETL 2026-01-15';

-- Launch workers again after resuming to Ready
exec z.usp_TaskQueueExecuteBatch @BatchName = N'Nightly ETL 2026-01-15';

-- Or restart a batch in any state (when no tasks are Running):
-- assigns a new ExecutionID and resets all tasks to Pending with 0 attempts
exec z.usp_TaskQueueRestartBatch @BatchName = N'Nightly ETL 2026-01-15';
exec z.usp_TaskQueueExecuteBatch @BatchName = N'Nightly ETL 2026-01-15';
```

- `StopBatch`, `ResumeBatch`, and `RestartBatch` open a transaction internally and roll back the active transaction on error (including caller work if nested).
- `ResumeBatch` rejects batches with any `Running` task (including an unlocked orphaned row awaiting recovery), any task with `CompletionState = 1` (terminal unmet), or any `Pending` task with `AttemptsStarted > MaxRetries`.
- `RestartBatch` resets task rows and assigns a new `ExecutionID`, but earlier executor side effects in application tables remain.

## Pattern 5: Direct worker invocation without Agent jobs

When you want to drive workers from your own sessions, test harness, or external orchestrator instead of SQL Server Agent jobs, publish the batch with `z.usp_TaskQueueStartBatch`, transition it to `Running`, run `z.usp_TaskQueueExecuteBatchWorker` on one or more dedicated connections, and finalize `Completed` yourself.

```sql
-- 1. Publish Draft -> Ready and verify a positive worker limit
declare @MaxWorkers int, @ExecutionID uniqueidentifier;
exec z.usp_TaskQueueStartBatch
	@BatchID = @BatchID,
	@RequireWorkerLimit = 1,
	@MaxConcurrentWorkers = @MaxWorkers output,
	@ExecutionID = @ExecutionID output;

-- 2. Transition Ready -> Running (direct caller owns Running and Completed transitions)
begin tran;
exec z.usp_TaskQueueLockBatchForChange @BatchID = @BatchID;
exec z.usp_TaskQueueSetAction @Action = N'DirectStart';
update z.TaskQueueBatch
set Status = 'Running', StartedAtUTC = sysutcdatetime(), FinishedAtUTC = null, LastErrorMessage = null
where BatchID = @BatchID and Status = 'Ready';
exec z.usp_TaskQueueSetAction;
commit;

-- 3. On one or more dedicated connections (no active transaction, implicit transactions off, no MARS):
exec z.usp_TaskQueueExecuteBatchWorker @BatchID = @BatchID;

-- 4. After all worker sessions exit, finalize the batch status in your caller
```

Calling `z.usp_TaskQueueExecuteBatchWorker` on a `Ready` (not `Running`) batch returns immediately without processing tasks.

## Pattern 6: Monitoring active work and querying the audit log

Use the monitoring views to inspect live and queued work, and query `z.TaskQueueLog` to trace every committed change and diagnostic event.

```sql
-- Currently executing attempts across all batches (including Stopped batches)
select BatchID, BatchName, BatchStatus, TaskID, TaskName, AttemptsStarted,
	WorkerSessionID, WorkerLoginTime, StartedAtUTC, IsTaskLockHeld
from z.v_TaskQueueRunningTasks
order by StartedAtUTC;

-- Pending and retryable Failed tasks in Running batches
select BatchID, BatchName, SortOrder, TaskID, TaskName, Status,
	AttemptsStarted, MaxRetries, AvailableAtUTC, LastErrorNumber, LastErrorMessage
from z.v_TaskQueuePendingTasks
order by BatchID, SortOrder, TaskID;

-- Trace one batch execution in chronological order
select LogID,
	LoggedAtUTC = z.fn_ZSequenceIDToDatetime(LogID),
	TaskID, Action, ChangeType, ActionID, LoginName, SessionID, BeforeJson, AfterJson
from z.TaskQueueLog
where BatchID = @BatchID
	and ExecutionID = @ExecutionID
order by LogID;

-- Optional: tag custom administrative maintenance writes in the audit log
declare @MaintenanceActionID uniqueidentifier = newid();
exec z.usp_TaskQueueSetAction @Action = N'ManualReconcile', @ActionID = @MaintenanceActionID;
-- ... perform targeted maintenance update on z.TaskQueueTasks ...
exec z.usp_TaskQueueSetAction; -- clear both keys when finished
```

- `z.v_TaskQueueRunningTasks.IsTaskLockHeld = 0` indicates an unlocked `Running` task. In a `Running` batch, the next worker pass recovers it automatically; in a `Stopped` batch, reconcile it before calling `ResumeBatch` or `RestartBatch`.
- Direct DML on `z.TaskQueueBatch` or `z.TaskQueueTasks` without `z.usp_TaskQueueSetAction` is automatically audited as `DirectInsert`, `DirectUpdate`, or `DirectDelete`.
