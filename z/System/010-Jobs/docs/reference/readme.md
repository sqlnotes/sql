# Jobs object reference

[Jobs](../readme.md)

Choose an object below to validate or convert schedules, create and manage database-owned SQL Server Agent service jobs, inspect running status, or run parallel T-SQL work through temporary Agent worker pools. Start with [usage and examples](../usage.md) for complete workflows, and see [architecture and troubleshooting](../architecture.md) for lifecycle diagrams, concurrency rules, and operational limits.

## Schedule functions

| Object | Responsibility |
| --- | --- |
| [z.fn_ValidateScheduleParameter](z.fn_ValidateScheduleParameter.md) | Validates readable schedule parameters and returns `NULL` on success or a diagnostic error message |
| [z.fn_CleanseScheduleParameter](z.fn_CleanseScheduleParameter.md) | Normalizes schedule parameters, aliases, defaults, and lists into a canonical representation |
| [z.fn_ToSQLAgentSchedule](z.fn_ToSQLAgentSchedule.md) | Translates readable schedule parameters into native SQL Agent `sysschedules` fields and database-prefixed names |
| [z.fn_FromSQLAgentSchedule](z.fn_FromSQLAgentSchedule.md) | Formats native SQL Agent `sysschedules` fields back into a human-readable schedule description |
| [z.fn_GetScheduleNamePrefix](z.fn_GetScheduleNamePrefix.md) | Returns the current database's `Schema z: [DatabaseName]: ` schedule-name prefix |
| [z.fn_ParseScheduleName](z.fn_ParseScheduleName.md) | Parses a legacy or database-prefixed Schema Z schedule name into its encoded native timing fields |

## Job and Agent helper functions

| Object | Responsibility |
| --- | --- |
| [z.fn_GetServiceJobName](z.fn_GetServiceJobName.md) | Builds the database-prefixed SQL Agent job name `z_(DatabaseName)_Name` (truncated to 128 characters) |
| [z.fn_GetServiceJobID](z.fn_GetServiceJobID.md) | Looks up the visible SQL Agent `job_id` for an unprefixed service name in the current database |
| [z.fn_GetJobIDFromJobName](z.fn_GetJobIDFromJobName.md) | Extracts a `uniqueidentifier` job ID from a SQL Agent T-SQL step session's `program_name` |
| [z.fn_IsSQLAgentRunning](z.fn_IsSQLAgentRunning.md) | Checks visible sessions in `sys.dm_exec_sessions` for a SQL Server Agent `program_name` |
| [z.fn_IsSQLJobRunning](z.fn_IsSQLJobRunning.md) | Checks visible local sessions for an active T-SQL job-step session matching a specific `job_id` |
| [z.fn_ResourceSQLScheduleOperation](z.fn_ResourceSQLScheduleOperation.md) | Returns the shared application-lock resource name used to serialize database job and schedule changes |
| [z.fn_SQLAgentScheduleTimeToTime](z.fn_SQLAgentScheduleTimeToTime.md) | Converts a SQL Agent `HHMMSS` integer time into a SQL `time(0)` value |

## Views

| Object | Responsibility |
| --- | --- |
| [z.v_ServiceJobs](z.v_ServiceJobs.md) | Lists visible SQL Agent jobs with enabled state, session-based execution indicator, and database-prefix metadata |
| [z.v_ServiceJobsWithSchedule](z.v_ServiceJobsWithSchedule.md) | Lists attached SQL Agent schedules and readable descriptions for the current database's service jobs |

## Service job and schedule procedures

| Object | Responsibility |
| --- | --- |
| [z.usp_CreateSchedule](z.usp_CreateSchedule.md) | Validates, creates, or reuses database-owned SQL Agent schedules and returns resolved schedule IDs |
| [z.usp_CreateServiceJob](z.usp_CreateServiceJob.md) | Creates or reconciles a database-owned SQL Agent job with a database guard, up to ten T-SQL steps, and schedules |
| [z.usp_CreateAllServiceJobs](z.usp_CreateAllServiceJobs.md) | Executes all `z.usp_CreateServiceJob_*` procedures in schema `z` and removes orphaned database schedules |
| [z.usp_GetJobStatus](z.usp_GetJobStatus.md) | Returns the native `msdb.dbo.sp_help_job` summary for one job or all visible jobs |
| [z.usp_StartServiceJob](z.usp_StartServiceJob.md) | Starts a database-owned service job through SQL Server Agent |
| [z.usp_StopServiceJob](z.usp_StopServiceJob.md) | Stops a running database-owned service job through SQL Server Agent |
| [z.usp_EnableServiceJob](z.usp_EnableServiceJob.md) | Enables a database-owned service job |
| [z.usp_DisableServiceJob](z.usp_DisableServiceJob.md) | Disables a database-owned service job |
| [z.usp_RemoveServiceJob](z.usp_RemoveServiceJob.md) | Removes a database-owned service job while preserving shared schedule definitions |
| [z.usp_RemoveOrphanedSchedule](z.usp_RemoveOrphanedSchedule.md) | Deletes unattached SQL Agent schedules owned by the current database |

## WorkerPool functions and procedures

| Object | Responsibility |
| --- | --- |
| [z.fn_WorkerPoolParentContext](z.fn_WorkerPoolParentContext.md) | Builds the 63-byte `CONTEXT_INFO` marker binding a WorkerPool `@ActionID` to the parent request |
| [z.fn_WorkerPoolIsParentActive](z.fn_WorkerPoolIsParentActive.md) | Checks whether the parent SQL request for a WorkerPool `@ActionID` is still active in `sys.dm_exec_requests` |
| [z.usp_WorkerPoolGetNames](z.usp_WorkerPoolGetNames.md) | Allocates a WorkerPool `@ActionID` and task procedure prefix and sets parent `CONTEXT_INFO` |
| [z.usp_WorkerPoolStart](z.usp_WorkerPoolStart.md) | Launches temporary Agent worker jobs (or runs inline for one worker) for an action or `@Group` |
| [z.usp_WorkerPoolWait](z.usp_WorkerPoolWait.md) | Waits for all temporary worker jobs of an `@ActionID` across all groups to finish, clears `CONTEXT_INFO`, and cleans up |
| [z.usp_WorkerPoolExecutor](z.usp_WorkerPoolExecutor.md) | Claims and runs generated task procedures via session semaphores while the parent request remains active |
| [z.usp_WorkerPoolCleanup](z.usp_WorkerPoolCleanup.md) | Removes idle temporary worker jobs and leftover task procedures for a specific or all abandoned actions |
