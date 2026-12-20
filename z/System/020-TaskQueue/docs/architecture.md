# Architecture and limitations

[TaskQueue](readme.md) · [Usage and workflow patterns](usage.md) · [Framework reference](reference/readme.md)

TaskQueue separates **persistent batch/task state** (`z.TaskQueueBatch`, `z.TaskQueueTasks`, `z.TaskQueueLog`) from **worker execution** (`z.usp_TaskQueueExecuteBatch` and `z.usp_TaskQueueExecuteBatchWorker`). All state transitions serialize per batch through System semaphores so concurrent workers, lifecycle commands, and crash recovery cannot overwrite each other.

## Data model

```mermaid
erDiagram
    z_TaskQueueBatch ||--o{ z_TaskQueueTasks : "BatchID"
    z_TaskQueueBatch ||--o{ z_TaskQueueLog : "BatchID (logical)"
    z_TaskQueueTasks ||--o{ z_TaskQueueLog : "BatchID, TaskID (logical)"

    z_TaskQueueBatch {
        bigint BatchID PK
        uniqueidentifier ExecutionID
        nvarchar BatchName UK
        nvarchar BatchType
        nvarchar Description
        int MaxConcurrentWorkers
        varchar Status
        nvarchar LastErrorMessage
        datetime2 CreatedAtUTC
        datetime2 StartedAtUTC
        datetime2 FinishedAtUTC
    }
    z_TaskQueueTasks {
        bigint BatchID PK,FK
        int TaskID PK
        nvarchar TaskName
        nvarchar Description
        nvarchar ExecutorProcedure
        nvarchar Parameters
        bigint SortOrder
        varchar CompletionCondition
        varchar Status
        int MaxRetries
        int RetryIntervalSecond
        int AttemptsStarted
        datetime2 AvailableAtUTC
        uniqueidentifier ClaimToken
        smallint WorkerSessionID
        datetime WorkerLoginTime
        datetime2 CreatedAtUTC
        datetime2 StartedAtUTC
        datetime2 FinishedAtUTC
        int LastErrorNumber
        nvarchar LastErrorMessage
        tinyint CompletionState "computed"
    }
    z_TaskQueueLog {
        bigint LogID PK
        bigint BatchID
        int TaskID
        uniqueidentifier ExecutionID
        uniqueidentifier ActionID
        nvarchar Action
        varchar ChangeType
        nvarchar LoginName
        nvarchar ApplicationName
        nvarchar HostName
        smallint SessionID
        nvarchar BeforeJson
        nvarchar AfterJson
    }
```

- **`z.TaskQueueBatch`** and **`z.TaskQueueTasks`** reside on `[Default]` with `ROW` compression.
- **`z.TaskQueueLog`** is partitioned on `PS_SchemaZPartitionGeneric(LogID)` with `PAGE` compression, using the time-prefixed `z.SeqGeneralID` key formula (`z.fn_ZSequenceIDToDatetime(LogID)` decodes UTC time to the second) and managed by the [Partition retention policy](../../010-Partition/docs/reference/z.usp_ForcePartitionRetentionPolicy.md).

## Batch and task state lifecycles

### Batch status lifecycle (`z.TaskQueueBatch.Status`)

```mermaid
stateDiagram-v2
    [*] --> Draft : CreateBatch
    Draft --> Ready : StartBatch / RestartBatch
    Draft --> Running : ExecuteBatch (direct admission)
    Ready --> Running : ExecuteBatch (or direct worker caller)
    Ready --> Stopped : StopBatch
    Running --> Completed : ExecuteBatch guarded reconcile
    Running --> Stopped : StopBatch
    Stopped --> Ready : ResumeBatch (no Running / unmet tasks)
    Stopped --> Stopped : StopBatch (no-op)
    Completed --> Ready : RestartBatch (new ExecutionID)
    Stopped --> Ready : RestartBatch (new ExecutionID)
    Ready --> Ready : StartBatch / RestartBatch
```

`ExecutionID` is generated at batch creation and regenerated only by `z.usp_TaskQueueRestartBatch`. `ResumeBatch` preserves the existing `ExecutionID`, completed task progress, and retry schedules.

### Task status and `CompletionState` lifecycle (`z.TaskQueueTasks`)

```mermaid
stateDiagram-v2
    [*] --> Pending : AddTask (CompletionState = 0)
    Pending --> Running : Worker claims attempt (AttemptsStarted + 1)
    Running --> Succeeded : Executor succeeds
    Running --> Failed : Executor raises error or worker recovers unlocked attempt
    Failed --> Running : Retry claim when AttemptsStarted <= MaxRetries and AvailableAtUTC <= now
    Succeeded --> Pending : RestartBatch (resets AttemptsStarted = 0)
    Failed --> Pending : RestartBatch (resets AttemptsStarted = 0)
```

`CompletionState` is a deterministic non-persisted indexed computed `tinyint` column derived from `Status`, `CompletionCondition`, `AttemptsStarted`, and `MaxRetries`:

| `CompletionState` | Meaning | Conditions |
| --- | --- | --- |
| `0` | Unresolved (eligible or running) | `Pending`, `Running`, or `Failed` with retries remaining (`AttemptsStarted < 2147483647` and `convert(bigint, AttemptsStarted) < convert(bigint, MaxRetries) + 1`). |
| `1` | Terminal unmet (blocks higher `SortOrder` groups) | `Succeeded` when `CompletionCondition = 'Failed'`; or terminal `Failed` (retries exhausted or `AttemptsStarted = 2147483647`) when `CompletionCondition = 'Succeeded'`. |
| `2` | Satisfied (permits higher `SortOrder` groups) | `Succeeded` when `CompletionCondition in ('Succeeded', 'Finished')`; or terminal `Failed` when `CompletionCondition in ('Failed', 'Finished')`. |

Workers query `IX_z_TaskQueueTasks_BatchID_CompletionState_SortOrder_TaskID` to locate the lowest `SortOrder` having `CompletionState in (0, 1)`. An unmet (`1`) task prevents higher `SortOrder` groups from starting while allowing other eligible (`0`) tasks at the same `SortOrder` to finish.

## End-to-end execution flow

```mermaid
sequenceDiagram
    participant C as Caller
    participant E as z.usp_TaskQueueExecuteBatch
    participant J as SQL Agent (010-Jobs)
    participant W as z.usp_TaskQueueExecuteBatchWorker
    participant S as System Semaphores
    participant X as Executor Procedure

    C->>E: Exec z.usp_TaskQueueExecuteBatch
    E->>E: Verify Agent running, no tran, implicit_transactions off
    E->>S: LockBatchForChange (Transaction)
    E->>J: Create/reuse unscheduled worker jobs (DeleteAfterExecution = 3)
    E->>E: Set batch Running (capture StartedAtUTC) and commit
    E->>E: Wait 5 ms, enter 1 s polling loop

    loop Tracked worker jobs exist
        E->>J: Check sysjobs & z.fn_IsSQLJobRunning
        alt Not yet started and NextStartAttemptAtUTC <= now
            alt StartAttempts < 3
                E->>J: msdb.dbo.sp_start_job (every >= 10 s)
            else 10 s after 3rd attempt with no visible start
                E->>J: msdb.dbo.sp_delete_job (log WorkerJobRemoved / Error)
            end
        end
    end

    J->>W: Start worker session
    loop While batch is Running and earliest unfinished SortOrder can progress
        W->>S: Begin tran + LockBatchForChange (Transaction)
        W->>W: Recover unlocked Running tasks (IsTaskLockHeld = 0 -> Failed)
        W->>W: Find earliest SortOrder with CompletionState in (0, 1)
        W->>W: Pick due task from v_TaskQueuePendingTasks (else commit + wait 300 ms)
        W->>S: Acquire worker capacity semaphore (Session, timeout 0, wait 1 s on -1)
        W->>S: Acquire task semaphore slot 1 (Session, timeout 0)
        W->>W: Claim task (Running, ClaimToken, AttemptsStarted + 1) and commit
        W->>X: Exec @ExecutorProcedure @Parameters = @Parameters (XACT_ABORT ON)
        X-->>W: Return or raise SQL error (rollback open executor tran on catch)
        W->>S: Begin tran + LockBatchForChange (Transaction)
        W->>W: Update outcome guarded by Status = Running and ClaimToken
        W->>S: Release task & worker semaphores (SuppressException = 1)
        W->>W: Commit outcome
    end

    E->>S: Begin tran + LockBatchForChange (Transaction)
    E->>E: Guarded update Running -> Completed (matching ExecutionID & StartedAtUTC)
    E->>E: Commit (if 0 workers started and update matched, log WorkerLaunchError and throw)
```

### Launcher behavior (`z.usp_TaskQueueExecuteBatch`)

- **Admission and job creation**: Resolves the batch, locks it for change, verifies `Status in ('Draft', 'Ready')` and `MaxConcurrentWorkers > 0`, and validates that the full Agent job name (`z_(<DB>)_TaskQueue-<BatchID>-<ExecutionID>-<MaxConcurrentWorkers>`) does not exceed `128` characters. Admission and unscheduled job definitions (`@CreateSchedule = 0`, `@DeleteAfterExecution = 3`, `@SetJobOwnerToSA = 0`) commit together.
- **Job name reuse**: An existing Agent job with the exact same name is reused as configured, so its command must run `z.usp_TaskQueueExecuteBatchWorker` for that batch and its deletion mode must be "on completion."
- **Polling and start retries**: After a 5 ms delay, one loop polls tracked jobs with a 1-second delay between passes, requesting up to `3` `msdb.dbo.sp_start_job` calls at least `10` seconds apart. A visible running session (`z.fn_IsSQLJobRunning = 1`) marks the job started and tracks it until it disappears from `msdb.dbo.sysjobs`. A tracked job found missing from `sysjobs` (including one that completed between polls or vanished when an Agent call errored) also counts as started.
- **Idle job cleanup**: Ten seconds after the third start attempt, if the job still exists and no worker session was ever seen, the launcher stops tracking it and calls `msdb.dbo.sp_delete_job` (`@delete_unused_schedule = 1`, `@delete_history = 1`). Successful launcher deletion logs `WorkerJobRemoved` and does **not** count as a worker start; deletion failures log `WorkerJobRemoveError` and leave the job for manual cleanup.
- **Guarded finalization**: When all tracked jobs leave tracking, the launcher sets `Status = 'Completed'` and `FinishedAtUTC` only if the batch is still `Running` with the exact same `ExecutionID` and `StartedAtUTC`. A concurrent `StopBatch`, `ResumeBatch`, or newer launch turns this update into a successful no-op. If no worker job counted as started and the guarded update matched, the launcher stores the error in `z.TaskQueueBatch.LastErrorMessage`, commits, logs `WorkerLaunchError`, and throws error `50000`.

### Worker behavior (`z.usp_TaskQueueExecuteBatchWorker`)

- **Execution loop and wait intervals**: Runs one task at a time on a dedicated connection (no active transaction, implicit transactions off, no MARS or interleaved commands). Polls every `300 ms` when due tasks are not yet available (`AvailableAtUTC > sysutcdatetime()` or another worker is running at the same `SortOrder`), and every `1 s` when worker capacity is saturated (`@BatchSlot = -1`). A negative capacity result other than `-1` exits the worker loop cleanly; a task-lock failure (`@TaskSlot <= 0`) throws error `50000` after cleanup.
- **Crash recovery**: On each claim pass under the batch change lock, the worker checks `z.v_TaskQueueRunningTasks` for `IsTaskLockHeld = 0` in the current `Running` batch and marks those rows `Failed` (`LastErrorNumber = 50000`), preserving `AttemptsStarted` and scheduling retry via `RetryIntervalSecond` (minimum `1` second). Recovery relies on the session application lock rather than elapsed time or DMV presence. An interrupted but still-connected session retains its lock until disconnected. A worker only recovers `Running` batches; orphaned `Running` tasks in a `Stopped` batch require manual reconciliation before `ResumeBatch` or `RestartBatch`.
- **Claim-guarded commit and cleanup**: Before invoking the executor, the worker commits `Status = 'Running'` with a fresh `ClaimToken`. When recording the outcome, the `UPDATE` requires `Status = 'Running'` and `ClaimToken = @ClaimToken`, preventing a stale worker from overwriting a newer attempt. Semaphore releases run with `@SuppressException = 1` and `XACT_ABORT OFF` before commit so a release warning cannot roll back the saved task outcome.

## Shared contracts

### Semaphore hierarchy

TaskQueue uses three System semaphore namespaces (`z.usp_AcquireSemaphore` / `z.usp_ReleaseSemaphore`):

| Semaphore pattern | Helper | Owner | Slots | Purpose |
| --- | --- | --- | --- | --- |
| `z.TaskQueue.Batch:<BatchID>` | `z.usp_TaskQueueLockBatchForChange` | `Transaction` | `1` | Serializes lifecycle mutations, worker claims, crash recovery, and outcome recording for one batch (unlimited wait; released on commit/rollback). |
| `z.TaskQueue.Worker:<BatchID>` | `z.fn_TaskQueueGetBatchSemaphore` | `Session` | `MaxConcurrentWorkers` | Enforces per-batch concurrent task limit across workers (`@LockTimeout = 0`). Increasing `MaxConcurrentWorkers` can admit waiting workers on subsequent claims, though Agent job count is fixed at launch. |
| `z.TaskQueue.Task:<BatchID>:<TaskID>` (slot resource `1-z.TaskQueue.Task:<BatchID>:<TaskID>`) | `z.fn_TaskQueueGetTaskSemaphore`, `z.fn_TaskQueueGetTaskSemaphoreSlot` | `Session` | `1` | Protects single-attempt execution ownership and drives `z.v_TaskQueueRunningTasks.IsTaskLockHeld` recovery checks (`@LockTimeout = 0`). |

### Transaction ownership rules

| Procedure group | Transaction behavior |
| --- | --- |
| `CreateBatch`, `AddTask`, `StartBatch` | Participate in the caller's transaction and do not begin, commit, roll back, or alter session settings. Under an explicit transaction, `LockBatchForChange` serializes concurrent writes and ID/order allocation; in autocommit, the batch lock is skipped and competing inserts can claim the same ID. With implicit transactions on, table access can open a caller-owned transaction. |
| `StopBatch`, `ResumeBatch`, `RestartBatch` | Open a short transaction (`BEGIN TRAN` / `COMMIT`) and acquire `LockBatchForChange`. A successful nested call leaves the caller's outer transaction open; any error rolls back the active transaction (`if @@trancount > 0 rollback`), including caller work. |
| `ExecuteBatch`, `ExecuteBatchWorker` | Require `@@trancount = 0` and implicit transactions off (`@@options & 2 = 0`), set `XACT_ABORT ON`, and manage their own short internal transactions. |
| `LockBatchForChange` | Acquires the transaction-scoped batch semaphore when `@@trancount > 0`; returns immediately as a no-op when `@@trancount = 0`. |

### Indexed computed column `SET` options

Because `z.TaskQueueTasks.CompletionState` is an indexed computed column (and `IX_z_TaskQueueTasks_BatchID_TaskID` is a filtered index), any session that inserts, updates, or deletes rows in `z.TaskQueueTasks` must run with:

- `ANSI_NULLS ON`
- `ANSI_PADDING ON`
- `ANSI_WARNINGS ON`
- `ARITHABORT ON`
- `CONCAT_NULL_YIELDS_NULL ON`
- `QUOTED_IDENTIFIER ON`
- `NUMERIC_ROUNDABORT OFF`

### Audit log actions and JSON schema (`z.TaskQueueLog`)

`z.TRI_TaskQueueBatch` and `z.TRI_TaskQueueTasks` log every committed row change in the same transaction (`NULL` `TaskID` denotes a batch row). Rolled-back changes leave no log entries. `BeforeJson` and `AfterJson` include all operational columns (including `Parameters` and `NULL` values) and exclude the derived `CompletionState` column.

| `Action` | `ChangeType` | Source | Payload notes |
| --- | --- | --- | --- |
| `Create`, `AddTask`, `Start`, `Stop`, `Resume`, `Restart`, `Reconcile`, `Recover` | Trigger (`Insert`/`Update`) | Lifecycle procedures & launcher/worker | Full before/after row JSON. `Restart` logs the batch update and all reset tasks under the new `ExecutionID` and shared `ActionID`, preserving the old `ExecutionID` in the batch row's `BeforeJson`. |
| `ExecuteTask` | Trigger (`Update`) | `z.usp_TaskQueueExecuteBatchWorker` | Claim and completion share one `ActionID` per attempt; retries receive a new `ActionID`. Failure completion includes `LastErrorNumber` and `LastErrorMessage` in `AfterJson`. |
| `DirectInsert`, `DirectUpdate`, `DirectDelete` | Trigger | Direct DML without `z.usp_TaskQueueSetAction` | Fallback action when `SESSION_CONTEXT(N'z.TaskQueue.Action')` is unset or empty. |
| `WorkerError` | `Insert` | `z.usp_TaskQueueExecuteBatchWorker` `CATCH` | Written after rolling back any open transaction; `TaskID` populated when selected. `AfterJson` uses [`z.fn_GetFullErrorJson()`](../../docs/reference/functions.md#zfn_getfullerrorjson) (`ErrorNumber`, `ErrorSeverity`, `ErrorState`, `ErrorProcedure`, `ErrorLine`, `ErrorMessage`). Worker rethrows even if log insert fails. |
| `WorkerJobStartError`, `WorkerJobRemoveError` | `Insert` | `z.usp_TaskQueueExecuteBatch` | `AfterJson` contains `BatchName`, `StartedAtUTC`, `WorkerNumber`, `JobName` (service name), `JobID`, `StartAttempts`, and formatted `ErrorMessage`. |
| `WorkerJobRemoved` | `Insert` | `z.usp_TaskQueueExecuteBatch` | `AfterJson` contains `BatchName`, `StartedAtUTC`, `WorkerNumber`, `JobName`, `JobID`, and `StartAttempts`. |
| `WorkerLaunchError` | `Insert` | `z.usp_TaskQueueExecuteBatch` | Written after zero-worker launch finalization; `AfterJson` contains `BatchName`, `StartedAtUTC`, and `ErrorMessage`. If diagnostic log writes fail, the launcher prints the failure to the caller. |

Client-supplied host, application, and action labels are diagnostic metadata rather than security boundaries.

## Upgrade and migration notes

- **Deprecated objects ([`post/DeprecatedObject.sql`](../post/DeprecatedObject.sql))**: Drops legacy procedure names (`z.usp_AddTaskQueueTask`, `z.usp_CreateTaskQueueBatch`, `z.usp_ExecuteTaskQueueBatch`, `z.usp_ResolveTaskQueueBatch`, `z.usp_RestartTaskQueueBatch`, `z.usp_ResumeTaskQueueBatch`, `z.usp_RunTaskQueueWorker`, `z.usp_TaskQueueRunWorker`, `z.usp_TaskQueueExecuteWorker`, `z.usp_SetTaskQueueAction`, `z.usp_StartTaskQueueBatch`, `z.usp_StopTaskQueueBatch`, `z.usp_ValidateTaskQueueBatch`, `z.usp_TaskQueueValidateBatch`, `z.usp_TaskQueuePrepareCommand`) and the retired `z.v_TaskQueueActiveTasks` view. Drain workers first and update all callers, job steps, and `EXECUTE` grants to the current `z.usp_TaskQueue<Verb><Object>` names and `z.v_TaskQueueRunningTasks` / `z.v_TaskQueuePendingTasks`.
- **Version `0.0.1` migrations ([`versions/0.0.1`](../versions/0.0.1))**:
  - `z.TaskQueueBatch.BatchType.sql`: Adds `BatchType` (default `N'Unclassified'`) and `IX_z_TaskQueueBatch_BatchType` to existing installations.
  - `z.TaskQueueTasks.Executor.sql`: Migrates an empty legacy `TaskBody` table to `ExecutorProcedure nvarchar(300) not null` and nullable `Parameters nvarchar(max)`. Populated legacy `TaskBody` tables raise error `50000` because no executor mapping can be inferred automatically—migrate rows explicitly before deploying.
  - `z.TaskQueueTasks.ExecutionIndexes.sql`: Migrates retired `Blocked` and `NeedsReview` task statuses (`AttemptsStarted = 0` becomes `Pending` preserving `AvailableAtUTC`; `AttemptsStarted > 0` becomes `Failed` with retry delay from migration time; ownership fields clear while preserving attempt counts, payloads, retry settings, and diagnostics), updates `CK_z_TaskQueueTasks_Status`, replaces the known legacy `CompletionState` expression, and preserves/rebuilds supported single-partition filegroup execution indexes (`IX_z_TaskQueueTasks_BatchID_CompletionState_SortOrder_TaskID` and filtered `IX_z_TaskQueueTasks_BatchID_TaskID`). Unfamiliar definitions, persisted `CompletionState`, standalone statistics, or unsupported index options raise error `50000` for manual review.
