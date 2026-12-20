# z.usp_TaskQueueExecuteBatch

[TaskQueue](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_TaskQueueExecuteBatch.sql)

## Purpose and behavior

Primary entry point for running a `Draft` or `Ready` batch using temporary unscheduled SQL Server Agent worker jobs created through the [Jobs module](../../../010-Jobs/docs/readme.md), waiting for all tracked workers to exit, and finalizing the batch as `Completed`.

Execution flow:

1. Verifies local SQL Server Agent is running and visible (`z.fn_IsSQLAgentRunning() = 1`), no transaction is open (`@@trancount = 0`), and implicit transactions are off (`@@options & 2 = 0`). These requirements apply even to an empty batch.
2. Resolves the batch via `z.usp_TaskQueueResolveBatch`.
3. In one admission transaction under `z.usp_TaskQueueLockBatchForChange`:
   - Verifies `Status in ('Draft', 'Ready')` and `MaxConcurrentWorkers > 0`, and captures `@ExecutionID` and `@LaunchStartedAtUTC`.
   - Validates that `z_(<DB>)_TaskQueue-<BatchID>-<ExecutionID>-<MaxConcurrentWorkers>` does not exceed `128` characters.
   - For workers `1..MaxConcurrentWorkers`, looks up `z.fn_GetServiceJobID(@Name)` and creates any missing unscheduled Agent job via `z.usp_CreateServiceJob` (`@CreateSchedule = 0`, `@DeleteAfterExecution = 3`, `@SetJobOwnerToSA = 0`) running `exec z.usp_TaskQueueExecuteBatchWorker @BatchID = <BatchID>;`. An existing job with the same name is reused as configured.
   - Updates `z.TaskQueueBatch` to `Status = 'Running'`, `StartedAtUTC = @LaunchStartedAtUTC`, `FinishedAtUTC = null`, `LastErrorMessage = null` under audit action `'Start'` and commits.
4. Waits `5 ms`, then polls tracked jobs in a loop with a `1 s` delay between full passes:
   - If a job is no longer in `msdb.dbo.sysjobs`, counts it as started (`@AnyWorkerStarted = 1`) and removes it from tracking.
   - If `z.fn_IsSQLJobRunning(@JobID) = 1`, marks it started (`@AnyWorkerStarted = 1`) and keeps tracking until it disappears from `sysjobs`.
   - Otherwise, requests up to `3` starts via `msdb.dbo.sp_start_job` spaced at least `10 s` apart (logging `WorkerJobStartError` on failure if the job still exists, or counting it as started if it already vanished).
   - Ten seconds after the 3rd start request with no visible start, removes the job from tracking and calls `msdb.dbo.sp_delete_job` (`@delete_unused_schedule = 1`, `@delete_history = 1`), logging `WorkerJobRemoved` (does **not** count as started) or `WorkerJobRemoveError`.
5. In a guarded finalization transaction under `z.usp_TaskQueueLockBatchForChange` and audit action `'Reconcile'`, sets `Status = 'Completed'`, `FinishedAtUTC = sysutcdatetime()`, and `LastErrorMessage = isnull(@LaunchError, LastErrorMessage)` **only if** `Status = 'Running'`, `ExecutionID = @ExecutionID`, and `StartedAtUTC = @LaunchStartedAtUTC`.
6. If zero workers counted as started and the guarded update matched, logs `WorkerLaunchError` in `z.TaskQueueLog` and throws error `50000`.

## Parameters and defaults

```text
@BatchID bigint = null
@BatchName nvarchar(128) = null
```

- `@BatchID` / `@BatchName`: Selects the batch via `z.usp_TaskQueueResolveBatch` (`@BatchID` takes precedence).

## Results and side effects

No result set.

- Creates and starts up to `MaxConcurrentWorkers` temporary SQL Server Agent jobs (`@DeleteAfterExecution = 3`), transitions `z.TaskQueueBatch` `Draft`/`Ready` -> `Running` -> `Completed`, and writes diagnostic events (`WorkerJobStartError`, `WorkerJobRemoved`, `WorkerJobRemoveError`, `WorkerLaunchError`) to `z.TaskQueueLog` when applicable (printing a message if a diagnostic log insert fails).
- `Completed` means the launcher finished tracking its worker jobs—not that every task succeeded. Inspect [z.TaskQueueTasks](z.TaskQueueTasks.md) to evaluate task outcomes.
- Throws error `50000` when:
  - SQL Server Agent is not running or not visible.
  - A transaction is open or `IMPLICIT_TRANSACTIONS` is `ON`.
  - The batch does not exist, is not `Draft`/`Ready`, has `MaxConcurrentWorkers <= 0`, or was already admitted by another session.
  - The coordination database name makes the generated Agent job name exceed `128` characters.
  - Zero worker jobs ever started and this launch still owns the `Running` batch at finalization.

## Transactions, permissions, and limits

- **No caller transaction**: Sets `nocount, xact_abort on`; requires `@@trancount = 0` and `IMPLICIT_TRANSACTIONS OFF`.
- **Concurrent launches**: A second launcher cannot admit the same `Running` batch. If `StopBatch`, `ResumeBatch`, or a newer launch changes the batch while this launcher is polling, its guarded finalization update becomes a successful no-op.
- **Permissions**: Callers need Agent job-management permissions (`SQLAgentUserRole` or equivalent in `msdb`), visibility into Agent jobs and T-SQL sessions (see [Jobs permissions and visibility](../../../010-Jobs/docs/reference/supporting-objects.md#zfn_issqljobrunning)), `EXECUTE` on TaskQueue/Jobs procedures, `SELECT`/`UPDATE` on `z.TaskQueueBatch`, and `INSERT` on `z.TaskQueueLog`. Each worker job runs as its owner (`@SetJobOwnerToSA = 0`).

## Example

```sql
exec z.usp_TaskQueueExecuteBatch @BatchID = @BatchID;
```

## Dependencies

`z.TaskQueueBatch`, `z.TaskQueueLog`, `z.usp_TaskQueueResolveBatch`, `z.usp_TaskQueueLockBatchForChange`, `z.usp_TaskQueueSetAction`, `z.fn_IsSQLAgentRunning`, `z.fn_GetServiceJobID`, `z.usp_CreateServiceJob`, `z.fn_IsSQLJobRunning`, `z.fn_GetFullErrorMessage`, `msdb.dbo.sysjobs`, `msdb.dbo.sp_start_job`, `msdb.dbo.sp_delete_job`.
