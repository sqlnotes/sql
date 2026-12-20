# Jobs usage

[Jobs](readme.md) · [Architecture and troubleshooting](architecture.md) · [Object reference](reference/readme.md)

Run all Jobs procedures and views from the database that owns the work. Schedules and jobs are stored in `msdb` with database-specific names so multiple databases on the same instance stay isolated.

## Inspecting jobs and previewing schedules

List this database's service jobs and preview how a readable schedule translates into native SQL Server Agent fields before making any changes in `msdb`:

```sql
-- Service jobs owned by the current database
select	JobName, ServiceName, IsActive, IsExecuting
from z.v_ServiceJobs
where IszServiceJob = 1;

-- Preview native SQL Agent schedule fields without creating anything
select	*
from z.fn_ToSQLAgentSchedule('Daily', 1, null, 'Minute', 15, '08:00-17:00', default, default);
```

To inspect native SQL Agent job status (current execution state, step, retry count, and previous outcome), call [z.usp_GetJobStatus](reference/z.usp_GetJobStatus.md):

```sql
exec z.usp_GetJobStatus; -- All jobs visible to the caller
exec z.usp_GetJobStatus @JobName = N'z_(MyDB)_Daily processing';
```

Pass `@JobID` instead to select by native `uniqueidentifier` job ID; `@JobName` expects the complete SQL Agent job name without automatic prefixing.

For a scalar check of whether a job currently has a visible local T-SQL step session, use [z.fn_IsSQLJobRunning](reference/z.fn_IsSQLJobRunning.md):

```sql
select	j.job_id JobID,
		j.name JobName,
		z.fn_IsSQLJobRunning(j.job_id) IsRunning
from msdb.dbo.sysjobs j;
```

## Creating and updating multi-step service jobs

[z.usp_CreateServiceJob](reference/z.usp_CreateServiceJob.md) creates or reconciles a job named `z_(DatabaseName)_Name` with a database-availability guard step followed by up to ten T-SQL command steps (`@Command` through `@Command10`):

```sql
exec z.usp_CreateServiceJob
	@Name = N'Daily processing',
	@Command = N'exec dbo.usp_PrepareData;',
	@IntradayFrequency = 'Specific',
	@ByTime = '14:00',
	@Command2 = N'exec dbo.usp_ProcessData;',
	@Command3 = N'exec dbo.usp_FinishData;';
```

Key behaviors:

- **Command filtering and naming**: Commands are collected in parameter order (`@Command` through `@Command10`). `NULL`, empty, and ASCII-whitespace-only entries (space, tab, LF, VT, FF, CR) are ignored; retained command text is unchanged. Supplying only `@Command2` is valid. If no commands remain, only the database guard step is created (quitting with success when its check passes). `@Command` retains the job name as its step name; `@Command2`–`@Command10` are named `Command 2`–`Command 10`.
- **Job name truncation**: Complete job names (`z_(DatabaseName)_Name`) are returned as `nvarchar(128)` by [z.fn_GetServiceJobName](reference/z.fn_GetServiceJobName.md) and silently truncated at 128 UTF-16 code units. Creation, lookup, lifecycle operations, and removal share the same truncated identity, so two input names with the same truncated result refer to the same job.
- **Idempotent updates**: Reapplying a definition updates non-`NULL` description/category and deletion mode, preserves a manually disabled state, and restores managed steps. Intact step structures preserve execution-context, proxy, and output overrides; changing the command count or repairing missing managed steps rebuilds managed steps with creation defaults. Unknown custom extra steps raise an error and must be removed before reapplying.
- **Automatic deletion (`@DeleteAfterExecution`)**: Accepts native SQL Agent values:

| Value | Delete the job |
| --- | --- |
| `0` | Never (default) |
| `1` | When it succeeds |
| `2` | When it fails |
| `3` | When it completes, regardless of outcome |

Guard rejection currently ends the job reporting success, so modes `1` and `3` also apply to a guarded skip.

To reconcile all subsystem service jobs registered as `z.usp_CreateServiceJob_*` procedures in schema `z` and remove unattached database schedules in one call:

```sql
exec z.usp_CreateAllServiceJobs;
```

## Schedule vocabulary

These eight parameters are shared by [z.fn_ValidateScheduleParameter](reference/z.fn_ValidateScheduleParameter.md), [z.fn_CleanseScheduleParameter](reference/z.fn_CleanseScheduleParameter.md), [z.fn_ToSQLAgentSchedule](reference/z.fn_ToSQLAgentSchedule.md), [z.usp_CreateSchedule](reference/z.usp_CreateSchedule.md), and [z.usp_CreateServiceJob](reference/z.usp_CreateServiceJob.md):

| Parameter | What to supply |
| --- | --- |
| `@Frequency` | When the schedule repeats: `Daily`, `Weekly`, `Monthly`, or `Specific`; `Agent Start` and `Idle` follow Agent events. |
| `@Interval` | Number of days, weeks, or months between occurrences of a recurring schedule. |
| `@ByDay` | Days or dates to include: comma-separated weekday names/numbers for `Weekly`, day numbers `1`–`31` or relative phrases (such as `First Monday`) for `Monthly`, and date-time values for `Specific`. |
| `@IntradayFrequency` | How work repeats within a scheduled day: `Hourly`, `Minute`, `Second`, or `Specific`. |
| `@IntradayInterval` | Number of hours, minutes, or seconds between runs when repeating within the day. |
| `@ByTime` | Comma-separated `HH:mm[:ss]` times or time ranges within the day. Repeating frequencies use ranges; `Specific` intraday uses times. |
| `@StartDate`, `@EndDate` | First and last allowed dates for recurring schedules. Omit `@StartDate` to use SQL Server's local date; omitted `@EndDate` defaults to `9999-12-31`. `Specific` schedules derive dates from `@ByDay` and ignore `@StartDate`/`@EndDate`. |

Validation and matching rules:

- **Collation independence**: Schedule keywords are case-insensitive and accent-sensitive (`Latin1_General_100_CI_AS`) regardless of database collation. Database names and command text preserve their original text.
- **Time ranges**: A lone repeating start time expands through one second before that time (inspect native output rather than assuming cross-midnight support). Explicit reversed ranges are rejected.
- **Validation before write**: Any invalid or empty list member rejects the complete definition with error `51000` before changing existing jobs or schedules. Call `z.fn_ValidateScheduleParameter` with the same eight arguments to inspect the diagnostic (`NULL` means valid). Unused parameters for the selected frequency are ignored; manual-only job creation is not inferred from an empty or invalid schedule.
- **Reuse and drift detection**: Daily schedules with interval `1` may reuse an equivalent schedule that has already started; use the JSON integer array returned through `z.usp_CreateSchedule @ScheduleIDs` to identify resolved schedules. If an existing named schedule's timing was edited without renaming it, creation raises error `51000` before creating any requested schedules. See [z.usp_CreateSchedule](reference/z.usp_CreateSchedule.md).

## Database ownership and schedule cleanup

Schedule names include the quoted current database: `Schema z: [MyDatabase]: <native fields>`. The complete name must fit 128 UTF-16 code units; overlength schedule names reject the complete definition rather than truncating.

- Reapply a job definition to migrate an existing job from legacy shared schedules to database-owned schedules (new schedules are attached before old ones are detached).
- Call [z.usp_RemoveOrphanedSchedule](reference/z.usp_RemoveOrphanedSchedule.md) to delete unattached schedules belonging to the current database. `@AllOrphanedSchedules = 1` is rejected; global and legacy schedule cleanup require separate administrative handling.
- Renaming a database changes its schedule prefix and requires reapplying job definitions explicitly.

## Parallel execution with WorkerPools

Use a WorkerPool when a stored procedure needs to fan out parameterless T-SQL tasks in parallel through temporary, self-deleting SQL Server Agent jobs without maintaining persistent queue tables. Callers must run in autocommit mode (`@@trancount = 0`, `IMPLICIT_TRANSACTIONS OFF`).

### Single-pool pattern

```sql
declare	@ActionID uniqueidentifier,
		@TaskPrefix sysname,
		@Sql nvarchar(max);

-- 1. Allocate ActionID, get prefix, and set CONTEXT_INFO on this request
exec z.usp_WorkerPoolGetNames
	@ActionID = @ActionID output,
	@TaskProcedurePrefix = @TaskPrefix output;

-- 2. Generate one parameterless task procedure per unit of work in schema z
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

-- 3. Start workers, wait for completion, clear CONTEXT_INFO, and clean up
exec z.usp_WorkerPoolStart
	@ActionID = @ActionID,
	@WorkerCount = 4;
```

When `@Wait = 1` (default) and `min(@WorkerCount, task count) = 1`, `z.usp_WorkerPoolStart` runs `z.usp_WorkerPoolExecutor` inline on the caller's session without creating SQL Server Agent jobs.

### Multi-group concurrent pattern (`@Group` and `@Wait = 0`)

When one operation needs independent concurrency caps for different work classes (for example, `Init` and `Incr` sub-pools), insert `<Group>_` immediately after `@TaskProcedurePrefix`, start each group with `@Wait = 0`, and finish with a single [z.usp_WorkerPoolWait](reference/z.usp_WorkerPoolWait.md) call:

```sql
declare	@ActionID uniqueidentifier,
		@TaskPrefix sysname;

exec z.usp_WorkerPoolGetNames
	@ActionID = @ActionID output,
	@TaskProcedurePrefix = @TaskPrefix output;

-- Create z.<TaskPrefix>Init_00001, z.<TaskPrefix>Incr_00001, etc.

exec z.usp_WorkerPoolStart @ActionID = @ActionID, @WorkerCount = 2, @Group = N'Init', @Wait = 0;
exec z.usp_WorkerPoolStart @ActionID = @ActionID, @WorkerCount = 4, @Group = N'Incr', @Wait = 0;

-- Wait for all groups under @ActionID, clear CONTEXT_INFO, and clean up
exec z.usp_WorkerPoolWait @ActionID = @ActionID;
```

Do not mix `@Wait = 0` and `@Wait = 1` on the same `@ActionID`, and do not modify `CONTEXT_INFO` between `z.usp_WorkerPoolGetNames` and `z.usp_WorkerPoolWait`. To reclaim artifacts left by killed or crashed parent sessions, run `exec z.usp_WorkerPoolCleanup;`.
