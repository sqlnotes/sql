# Architecture and troubleshooting

[Jobs](readme.md) · [Usage and examples](usage.md) · [Object reference](reference/readme.md)

Jobs bridges readable schedule definitions and parallel T-SQL fan-out to SQL Server Agent. Schedule functions validate, normalize, and translate definitions without modifying `msdb`; service-job procedures reconcile database-owned jobs and schedules under a database-local lock; WorkerPool procedures coordinate temporary, self-deleting Agent worker jobs using `CONTEXT_INFO` and session semaphores.

## Dependencies and installation

Jobs depends on the shared System foundation (`z.fn_SplitString`, `z.usp_AcquireSemaphore`, `z.usp_ReleaseSemaphore`, `z.usp_ExecuteProcedures`, `z.fn_GetFullErrorMessage`, and `z.SeqGeneralID`), SQL Server Agent, and `msdb` job/schedule procedures. The helpers never start the SQL Server Agent service.

See [System documentation](../../docs/readme.md) for deployment order.

## Service-job and schedule reconciliation

```mermaid
flowchart TD
    Input["Readable schedule and command parameters"] --> Validate["z.fn_ValidateScheduleParameter (Latin1_General_100_CI_AS)"]
    Validate -- "Error message" --> Err51000["Raise error 51000 before modifying msdb"]
    Validate -- "NULL (valid)" --> Cleanse["z.fn_CleanseScheduleParameter -> z.fn_ToSQLAgentSchedule"]
    Cleanse -- "0 rows or name > 128 chars" --> ErrLen["Raise error 51000 (no truncation)"]
    Cleanse -- "Native schedule rows" --> Lock["Acquire transaction lock z.fn_ResourceSQLScheduleOperation (15s timeout)"]
    Lock -- "Timeout / failure" --> Err51001["Raise error 51001"]
    Lock -- "Acquired" --> Sched["z.usp_CreateSchedule: check drift, reuse or create Schema z: [DB]: ..."]
    Sched --> Job["z.usp_CreateServiceJob: ensure category, upsert job, guard step + up to 10 user steps"]
    Job --> Attach["Attach new schedules before detaching old schedules"]
    Attach --> Commit["Commit transaction (release lock)"]
```

Key mechanics:

- **Validation and normalization**: [z.fn_ValidateScheduleParameter](reference/z.fn_ValidateScheduleParameter.md) returns `NULL` on valid input or a readable diagnostic; [z.fn_ToSQLAgentSchedule](reference/z.fn_ToSQLAgentSchedule.md) previews native Agent fields and returns no rows on invalid input or overlength schedule names. Both creation procedures reject invalid input with error `51000` before modifying schedules, jobs, or categories—an empty conversion never means "remove existing schedules."
- **Collation-independent keywords**: Schedule vocabulary uses explicit `Latin1_General_100_CI_AS` semantics so keywords such as `IDLE` and weekday/monthly phrases behave identically under case-sensitive or Turkish collations while preserving database names and user command text verbatim.
- **Database-scoped schedule naming**: [z.usp_CreateSchedule](reference/z.usp_CreateSchedule.md) creates or reuses schedules named `Schema z: [DatabaseName]: <native fields>` (via [z.fn_GetScheduleNamePrefix](reference/z.fn_GetScheduleNamePrefix.md)). Unicode and punctuation are preserved; overlength names (> 128 UTF-16 code units) reject the entire definition instead of truncating. Returned JSON `@ScheduleIDs` identify actual assignments, including reused historical schedules.
- **Managed job steps**: [z.usp_CreateServiceJob](reference/z.usp_CreateServiceJob.md) creates a database-availability guard step followed by up to ten retained user commands in parameter order (`NULL`, empty, and ASCII-whitespace-only entries are omitted). A failed user step stops the job with failure; an unavailable database ends the job reporting success without running user steps.
- **Database-local serialization**: [z.usp_CreateSchedule](reference/z.usp_CreateSchedule.md), [z.usp_CreateServiceJob](reference/z.usp_CreateServiceJob.md), [z.usp_RemoveServiceJob](reference/z.usp_RemoveServiceJob.md), and [z.usp_RemoveOrphanedSchedule](reference/z.usp_RemoveOrphanedSchedule.md) acquire a transaction-scoped exclusive lock on [z.fn_ResourceSQLScheduleOperation](reference/z.fn_ResourceSQLScheduleOperation.md) with a 15-second timeout (raising error `51001` on failure). The lock lasts until the outer transaction commits or rolls back; different databases serialize independently. Manual changes via native Agent tools and Agent's automatic job deletion do not participate in this lock.
- **Orphan cleanup**: Updating or removing a job preserves unused schedules. [z.usp_RemoveOrphanedSchedule](reference/z.usp_RemoveOrphanedSchedule.md) removes only unattached schedules matching the current database's prefix; legacy global schedules and other databases' schedules remain untouched, and `@AllOrphanedSchedules = 1` is rejected. [z.fn_ParseScheduleName](reference/z.fn_ParseScheduleName.md) and [z.fn_FromSQLAgentSchedule](reference/z.fn_FromSQLAgentSchedule.md) can inspect both legacy and database-prefixed schedule names.

See [z.usp_CreateSchedule](reference/z.usp_CreateSchedule.md) for start-date defaults, historical-start reuse, and timing-drift rules.

## Worker pools

Use a worker pool when a procedure needs to run a batch of generated, parameterless T-SQL task procedures in parallel through temporary SQL Server Agent jobs without creating persistent queue tables. The caller generates the task procedures and owns any status or error recording; Jobs creates and starts the temporary worker jobs, executes the tasks concurrently, and cleans up completed or stopped worker resources.

### Multi-group execution lifecycle

```mermaid
sequenceDiagram
    participant P as Parent Session
    participant G as z.usp_WorkerPoolGetNames
    participant S as z.usp_WorkerPoolStart
    participant A as SQL Agent Worker Jobs
    participant E as z.usp_WorkerPoolExecutor
    participant W as z.usp_WorkerPoolWait
    participant C as z.usp_WorkerPoolCleanup

    P->>G: Allocate @ActionID and @TaskPrefix
    G->>P: Set CONTEXT_INFO to z.WorkerPool:<ActionID> + request identity
    P->>P: Create z.usp_WorkerPool_<hex>_Task_[<Group>_]<suffix> procedures
    P->>S: Start group A (@Group = 'Init', @Wait = 0)
    S->>A: Create and start self-deleting Agent jobs (DeleteAfterExecution = 3)
    S-->>P: Return immediately (CONTEXT_INFO remains set)
    P->>S: Start group B (@Group = 'Incr', @Wait = 0)
    S->>A: Create and start self-deleting Agent jobs
    S-->>P: Return immediately
    P->>W: Wait across all groups for @ActionID
    par Concurrent workers
        A->>E: Run z.usp_WorkerPoolExecutor (@ActionID, @Group)
        E->>E: Check z.fn_WorkerPoolIsParentActive(@ActionID)
        E->>E: Claim task via session semaphore z.WorkerPoolTask:<object_id>
        E->>E: Execute task, drop procedure, release semaphore
    and Parent polling
        W->>W: Poll msdb.dbo.sysjobs and z.fn_IsSQLJobRunning until 3 idle checks
    end
    W->>P: Clear CONTEXT_INFO (0x)
    W->>C: Clean up idle jobs and leftover task procedures for @ActionID
    C-->>W: Done
    W-->>P: Return
```

For a single pool (`@Wait = 1`, default), `z.usp_WorkerPoolStart` runs `z.usp_WorkerPoolExecutor` inline when `min(@WorkerCount, task count) = 1`, or launches Agent jobs and calls `z.usp_WorkerPoolWait` automatically when `min(@WorkerCount, task count) > 1`.

### Contracts and behavior

- **[z.usp_WorkerPoolGetNames](reference/z.usp_WorkerPoolGetNames.md)**: Generates `@ActionID` from UTC time, `z.SeqGeneralID`, and `@@spid`, derives `@TaskProcedurePrefix`, and sets `CONTEXT_INFO` via [z.fn_WorkerPoolParentContext](reference/z.fn_WorkerPoolParentContext.md).
- **[z.usp_WorkerPoolStart](reference/z.usp_WorkerPoolStart.md)**: Requires autocommit mode (`@@trancount = 0`, `IMPLICIT_TRANSACTIONS OFF`), a non-null `@ActionID`, a positive `@WorkerCount`, and an optional `@Group` (`nvarchar(20)`, ASCII letters, digits, and hyphens only). Counts matching task procedures (`usp_WorkerPool_<32 hex digits>_Task_[<Group>_]*`). If zero matching procedures exist, clears `CONTEXT_INFO` only when `@Wait = 1` and returns immediately. If `@Wait = 1` and effective worker count (`min(@WorkerCount, task count)`) is `1`, runs [z.usp_WorkerPoolExecutor](reference/z.usp_WorkerPoolExecutor.md) inline without Agent jobs, clears `CONTEXT_INFO`, and calls [z.usp_WorkerPoolCleanup](reference/z.usp_WorkerPoolCleanup.md). Otherwise launches `min(@WorkerCount, task count)` unscheduled self-deleting Agent jobs (`@DeleteAfterExecution = 3`) named `WorkerPool_<32 hex digits>_[<Group>_]<n>`. When `@Wait = 1`, delegates waiting, `CONTEXT_INFO` clearing, and cleanup to [z.usp_WorkerPoolWait](reference/z.usp_WorkerPoolWait.md); when `@Wait = 0`, returns immediately with `CONTEXT_INFO` still set. Returns no result sets and does not inspect or throw on individual task outcomes.
- **[z.usp_WorkerPoolWait](reference/z.usp_WorkerPoolWait.md)**: Requires autocommit mode and a non-null `@ActionID`. Waits until all temporary Agent jobs matching `z_(<DatabaseName>)_WorkerPool_<32 hex digits>_*` across all groups are gone or report `z.fn_IsSQLJobRunning = 0` across three consecutive 1-second checks, clears `CONTEXT_INFO`, and calls `z.usp_WorkerPoolCleanup` (including in `catch` before rethrowing).
- **[z.usp_WorkerPoolExecutor](reference/z.usp_WorkerPoolExecutor.md)**: Scans matching `z.usp_WorkerPool_<32 hex digits>_Task_[<Group>_]*` procedures in name order, exits immediately if [z.fn_WorkerPoolIsParentActive](reference/z.fn_WorkerPoolIsParentActive.md) returns `0`, and claims each task with a non-blocking session semaphore (`z.WorkerPoolTask:<object_id>`). On unhandled task error or open transaction, rolls back, prints `z.fn_GetFullErrorMessage()`, drops the task procedure if it still exists, releases the semaphore, and continues.
- **[z.usp_WorkerPoolCleanup](reference/z.usp_WorkerPoolCleanup.md)**: Accepts an optional `@ActionID` (or sweeps all WorkerPool actions in the current database when `NULL`). Skips any action whose parent request is active (`z.fn_WorkerPoolIsParentActive = 1`) or that still has a running worker job (`z.fn_IsSQLJobRunning = 1`), removes idle matching Agent jobs across all groups via [z.usp_RemoveServiceJob](reference/z.usp_RemoveServiceJob.md), and drops leftover task procedures while holding each task's session semaphore.
- **[z.fn_WorkerPoolParentContext](reference/z.fn_WorkerPoolParentContext.md) / [z.fn_WorkerPoolIsParentActive](reference/z.fn_WorkerPoolIsParentActive.md)**: Format the 63-byte `'z.WorkerPool:<ActionID>'` marker bound to `(session_id, request_id, start_time)` and verify that exact request is still active in `sys.dm_exec_requests`.

### WorkerPool operational limits

- **Single `CONTEXT_INFO` owner**: Run one WorkerPool action at a time per connection, and do not modify `CONTEXT_INFO` in either the parent batch (between `z.usp_WorkerPoolGetNames` and `z.usp_WorkerPoolStart` / `z.usp_WorkerPoolWait`) or generated task procedures (especially when running inline with effective worker count `1`).
- **Multi-group wait discipline**: When running multiple groups under one `@ActionID`, pass `@Wait = 0` to every `z.usp_WorkerPoolStart` call and finish with `z.usp_WorkerPoolWait`; do not mix `@Wait = 0` and `@Wait = 1` on the same `@ActionID`.
- **DMV and Agent permissions**: Workers and cleanup require `VIEW SERVER STATE` (SQL Server 2019) or `VIEW SERVER PERFORMANCE STATE` (SQL Server 2022+) to observe the parent request in `sys.dm_exec_requests`, plus `msdb` job execution/deletion and `z` procedure execution/drop permissions.
- **Job name length**: Complete Agent job names (`z_(<DatabaseName>)_WorkerPool_<32 hex digits>_[<Group>_]<n>`) must fit SQL Agent's 128-character limit; `z.usp_WorkerPoolStart` rejects database name and `@Group` combinations that exceed it.

## Operational limits and troubleshooting

Use this checklist when a job cannot be created, a schedule is rejected, or a job appears not to be running:

- **Error `51000` (schedule validation, length, or drift)**:
  - Creation procedures reject invalid schedules (including any invalid or empty list member) with error `51000` before changing jobs, categories, or schedule attachments. Call [z.fn_ValidateScheduleParameter](reference/z.fn_ValidateScheduleParameter.md) to get the exact diagnostic message; [z.fn_ToSQLAgentSchedule](reference/z.fn_ToSQLAgentSchedule.md) returns no rows for invalid input.
  - A valid input can still return no rows from `z.fn_ToSQLAgentSchedule` (and fail with error `51000` in creation) if any complete database-prefixed schedule name exceeds 128 UTF-16 code units. Schedule names are never hashed or truncated.
  - A reused schedule must still match the timing encoded in its name. If a schedule was edited in `msdb` without being renamed, creation raises error `51000` identifying it before creating any requested schedules. Restore its timing or rename it before retrying (other jobs may share it). A matching schedule that was manually disabled remains disabled.
- **Error `51001` (lock timeout)**:
  - Error `51001` means the database-local lock (`z.fn_ResourceSQLScheduleOperation`) could not be acquired within 15 seconds or acquisition failed. Inspect competing transactions modifying jobs or schedules in the same database before retrying.
- **Job name truncation**:
  - Unlike schedule names, complete job names (`z_(DatabaseName)_Name`) are intentionally limited to `nvarchar(128)` by [z.fn_GetServiceJobName](reference/z.fn_GetServiceJobName.md) and truncated consistently across creation and lifecycle lookup. Two service names with the same truncated 128-character result identify the same job.
- **Managed step preservation and custom steps**:
  - Reapplying a job definition preserves manual disabling, notifications, server assignments, and `NULL` description/category inputs. Changing the command count or repairing a missing managed step rebuilds managed steps and resets step-specific execution-context, proxy, and output overrides; intact steps retain them. Unknown custom extra steps are rejected, and generated step names are reserved. See [z.usp_CreateServiceJob](reference/z.usp_CreateServiceJob.md) before customizing a managed job.
- **Partial-operation and permission failures**:
  - Verify the caller's `msdb` job/schedule permissions and that SQL Server Agent is running.
  - Job creation can create a missing job category outside the transaction protecting job and schedule changes; category creation can remain applied even if a later job change fails. If reconciliation fails inside a caller transaction, inspect `xact_state()` before retrying.
- **Session-based running detection**:
  - [z.fn_IsSQLAgentRunning](reference/z.fn_IsSQLAgentRunning.md), [z.fn_IsSQLJobRunning](reference/z.fn_IsSQLJobRunning.md), and [z.v_ServiceJobs](reference/z.v_ServiceJobs.md) inspect `sys.dm_exec_sessions.program_name` rather than Agent job history. Without `VIEW SERVER STATE` / `VIEW SERVER PERFORMANCE STATE`, other sessions are hidden and jobs appear idle. Non-T-SQL steps and inter-step gaps also report `0`.
- **Legacy schedules and database renames**:
  - Installation alone does not migrate existing Agent metadata; reapply a job definition to attach database-prefixed schedules before detaching old ones.
  - [z.usp_RemoveOrphanedSchedule](reference/z.usp_RemoveOrphanedSchedule.md) excludes legacy global schedules and other databases' schedules (`@AllOrphanedSchedules = 1` is rejected). Legacy orphans require separately scoped administrative cleanup.
  - Renaming a database creates a new schedule prefix; old schedule names remain until explicitly reconciled or cleaned up.
