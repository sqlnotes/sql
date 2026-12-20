# Jobs architecture

[Subsystem](readme.md) | [Object index](reference/readme.md)

Jobs connects readable schedule definitions to SQL Server Agent. The conversion functions let you preview a schedule; the creation procedures apply it to `msdb`; the lifecycle helpers operate on the resulting database-owned jobs.

## Dependencies and installation

System supplies z.fn_SplitString. SQL Server Agent, msdb job/schedule procedures and z.usp_AcquireSemaphore are required. The helpers do not start the Agent service.

See [System documentation](../../docs/readme.md) for deployment order.

## Data and control flow

Start with `z.fn_ValidateScheduleParameter` when you need to check a definition, or `z.fn_ToSQLAgentSchedule` when you want to preview the SQL Agent fields. Validation returns NULL on success or a readable error message. Conversion returns rows for valid input and no rows for invalid input. `z.fn_CleanseScheduleParameter` supplies the common normalized representation. Both creation procedures reject invalid input before changing schedules, jobs or categories; an empty conversion never means "remove the existing schedules."

Schedule words are case-insensitive and accent-sensitive, even when the database uses a case-sensitive or Turkish collation. This applies to words such as weekdays and monthly recurrence names; database identities and command text retain their original meaning.

`z.usp_CreateSchedule` creates or reuses schedules named `Schema z: [DatabaseName]: <native fields>`. Names preserve Unicode and punctuation. An overlength schedule name rejects the whole definition rather than being truncated. The returned schedule IDs identify the actual assignments, including reused schedules.

`z.usp_CreateServiceJob` creates a database availability check followed by up to ten user commands. Agent runs the retained commands in parameter order; NULL, empty and ASCII-whitespace-only commands add no step. A failed user command ends the job with failure. An unavailable database ends the job reporting success without running user commands. An empty command list is valid and creates only the database check.

Job and schedule definition changes are serialized within their owning database. A competing change waits up to 15 seconds; acquisition failure raises error 51001. Protection lasts until the outer transaction commits or rolls back. Different databases operate independently. Manual changes through native Agent tools and Agent's automatic job deletion do not participate in this coordination. Category creation can remain applied even when a later job change fails.

Updating or removing a job retains unused schedule definitions. Orphan cleanup removes only this database's unattached schedules; other databases' schedules and legacy global schedules remain. `AllOrphanedSchedules = 1` is rejected. Reverse conversion and name parsing can inspect both legacy and current schedule names.

[Schedule resolution](reference/z.usp_CreateSchedule.md) describes start-date defaults, reuse and timing drift.

## Worker pools

Use a worker pool when a procedure needs to run a batch of generated, parameterless T-SQL task procedures in parallel through temporary SQL Server Agent jobs without creating persistent queue tables. The caller generates the task procedures and owns any status or error recording; Jobs creates and starts the temporary worker jobs, executes the tasks concurrently, and cleans up completed or stopped worker resources.

### Workflow

1. Call `z.usp_WorkerPoolGetNames` to allocate `@ActionID`, get `@TaskProcedurePrefix`, and set the parent request's `CONTEXT_INFO` marker (`z.WorkerPool:<ActionID>`).
2. Create one parameterless procedure per unit of work in schema `z` whose name starts with `@TaskProcedurePrefix` (`usp_WorkerPool_<32 hex digits>_Task_`) plus a unique suffix. When running multiple concurrent sub-pools under one `@ActionID`, insert `<Group>_` immediately after `@TaskProcedurePrefix` (for example, `usp_WorkerPool_<32 hex digits>_Task_Init_00001`). Each task procedure should handle its own errors and drop itself when done. Commit any open transaction before starting workers.
3. Call `z.usp_WorkerPoolStart` on the same SQL request with implicit transactions off. For a single pool, leave `@Wait = 1` (default). For multiple concurrent groups under one `@ActionID`, call `z.usp_WorkerPoolStart` once per group with `@Group` and `@Wait = 0`, then call `z.usp_WorkerPoolWait @ActionID = @ActionID` to wait across all groups, clear `CONTEXT_INFO`, and run cleanup.

```sql
declare	@ActionID uniqueidentifier,
		@TaskPrefix sysname,
		@Sql nvarchar(max);

exec z.usp_WorkerPoolGetNames
	@ActionID = @ActionID output,
	@TaskProcedurePrefix = @TaskPrefix output;

select	@Sql = N'create procedure [z].' + quotename(@TaskPrefix + N'00001') + N'
as
begin
	set nocount, xact_abort on;
	begin try
		exec dbo.usp_DoUnitOfWork @ItemID = 1;
	end try
	begin catch
		if @@trancount > 0
			rollback;
		-- Record or handle the task error as needed.
	end catch;
	drop procedure if exists [z].' + quotename(@TaskPrefix + N'00001') + N';
end;';
exec(@Sql);

exec z.usp_WorkerPoolStart @ActionID = @ActionID, @WorkerCount = 4;
```

### Contracts and behavior

- **`z.usp_WorkerPoolGetNames`** ([SQL](../modules/1070%20Procedures/z.usp_WorkerPoolGetNames.sql)): Generates `@ActionID` from UTC creation time, `z.SeqGeneralID`, and `@@spid`, derives `@TaskProcedurePrefix`, and sets `CONTEXT_INFO` via `z.fn_WorkerPoolParentContext`.
- **`z.usp_WorkerPoolStart`** ([SQL](../modules/1070%20Procedures/z.usp_WorkerPoolStart.sql)): Requires autocommit mode (`@@trancount = 0`, `IMPLICIT_TRANSACTIONS OFF`), a non-null `@ActionID`, a positive `@WorkerCount`, and an optional `@Group` (`nvarchar(20)`, ASCII letters, digits, and hyphens only). Counts matching task procedures (`usp_WorkerPool_<32 hex digits>_Task_[<Group>_]*`). If zero matching task procedures exist, it clears `CONTEXT_INFO` only when `@Wait = 1` and returns immediately. If `@Wait = 1` and the effective worker count (`min(@WorkerCount, task count)`) is `1`, it runs `z.usp_WorkerPoolExecutor` inline on the caller's session without creating SQL Server Agent jobs, clears `CONTEXT_INFO`, and calls `z.usp_WorkerPoolCleanup`. Otherwise (when `@Wait = 0` or effective worker count is greater than `1`), it launches `min(@WorkerCount, task count)` unscheduled self-deleting Agent jobs (`@DeleteAfterExecution = 3`) named `WorkerPool_<32 hex digits>_[<Group>_]<n>`. When `@Wait = 1` (default), it delegates waiting, `CONTEXT_INFO` clearing, and cleanup to `z.usp_WorkerPoolWait`; when `@Wait = 0`, it returns immediately with `CONTEXT_INFO` still set so additional groups can start before the caller invokes `z.usp_WorkerPoolWait`. It returns no result sets and does not inspect or throw on individual task or worker outcomes.
- **`z.usp_WorkerPoolWait`** ([SQL](../modules/1070%20Procedures/z.usp_WorkerPoolWait.sql)): Requires autocommit mode and a non-null `@ActionID`. Waits until all temporary Agent jobs matching `z_(<DatabaseName>)_WorkerPool_<32 hex digits>_*` across all groups are gone or report `z.fn_IsSQLJobRunning = 0` across three consecutive 1-second checks, clears `CONTEXT_INFO`, and calls `z.usp_WorkerPoolCleanup` for `@ActionID` (including in `catch` before rethrowing).
- **`z.usp_WorkerPoolExecutor`** ([SQL](../modules/1070%20Procedures/z.usp_WorkerPoolExecutor.sql)): Invoked by each temporary worker job (or inline by `z.usp_WorkerPoolStart`) with `@ActionID` and optional `@Group`. Scans matching `z.usp_WorkerPool_<32 hex digits>_Task_[<Group>_]*` procedures in name order, exits immediately if `z.fn_WorkerPoolIsParentActive(@ActionID)` returns `0`, and claims each task with a non-blocking session semaphore (`z.WorkerPoolTask:<object_id>`). If a task procedure throws an unhandled error or leaves a transaction open, the executor rolls back, prints the error message, drops the task procedure if it still exists, releases the semaphore, and continues to the next task.
- **`z.usp_WorkerPoolCleanup`** ([SQL](../modules/1070%20Procedures/z.usp_WorkerPoolCleanup.sql)): Accepts an optional `@ActionID` (or sweeps all WorkerPool actions in the current database when `NULL`). Returns no result sets. Skips any action whose parent request is active (`z.fn_WorkerPoolIsParentActive = 1`) or that still has a running worker job (`z.fn_IsSQLJobRunning = 1`), removes idle matching Agent jobs across all groups via `z.usp_RemoveServiceJob`, and drops leftover task procedures while holding each task's session semaphore.
- **`z.fn_WorkerPoolParentContext` / `z.fn_WorkerPoolIsParentActive`** ([ParentContext](../modules/1010%20Functions/z.fn_WorkerPoolParentContext.sql), [IsParentActive](../modules/1020%20Functions/z.fn_WorkerPoolIsParentActive.sql)): Format `'z.WorkerPool:<ActionID>'` bound to the calling request's `(session_id, request_id, start_time)` and verify that exact request is still active in `sys.dm_exec_requests`.

### Operational limits

- WorkerPool relies on the caller's `CONTEXT_INFO` on the active SQL request. Run one WorkerPool action at a time per connection, and do not modify `CONTEXT_INFO` in either the parent batch (between `z.usp_WorkerPoolGetNames` and `z.usp_WorkerPoolStart`, or `z.usp_WorkerPoolWait` when using `@Wait = 0`) or generated task procedures (especially when running inline with effective worker count `1`). When running multiple groups under one `@ActionID`, pass `@Wait = 0` to every `z.usp_WorkerPoolStart` call and finish with `z.usp_WorkerPoolWait`; do not mix `@Wait = 0` and `@Wait = 1` on the same `@ActionID`.
- Workers and cleanup require permission to observe the parent request in `sys.dm_exec_requests` (`VIEW SERVER STATE` on SQL Server 2019, `VIEW SERVER PERFORMANCE STATE` on SQL Server 2022+) as well as `msdb` job execution/deletion and `z` procedure execution/drop permissions.
- Complete Agent job names (`z_(<DatabaseName>)_WorkerPool_<32 hex digits>_[<Group>_]<n>`) must fit SQL Agent's 128-character limit; `z.usp_WorkerPoolStart` rejects database names (and `@Group` combinations) that exceed this limit.

## Integration constraints

Preview schedules before creating a job. No conversion rows can mean invalid input or an overlength name; the validator supplies input diagnostics. Agent Start and Idle schedules are supported. Running checks observe visible Agent sessions and do not replace a job-history report.

Complete job names are limited to `nvarchar(128)` and are truncated consistently by creation and lifecycle lookup. Two service names with the same truncated result identify the same job. Schedule names instead fail when overlength.

Reapplying a definition preserves manual disabling, notifications, server assignments and NULL description/category inputs. A changed command count or missing managed step rebuilds the managed steps and resets step-specific execution-context, proxy and output overrides; intact steps retain them. Unknown custom extra steps are rejected. Generated step names are reserved for the library. See the [creation reference](reference/z.usp_CreateServiceJob.md) before customizing a managed job.

A reused schedule must still match the timing encoded in its name. Timing drift is rejected before creating requested schedules, and a matching disabled schedule stays disabled.

Existing jobs move to database-prefixed schedules when their definitions are reapplied; installation alone does not migrate Agent metadata. Legacy schedules still used by other jobs are preserved, and legacy orphans require separately scoped administrative cleanup. A database rename creates a new schedule namespace; old names are retained until explicitly reconciled or cleaned up.
