# Jobs object index

[Subsystem](../readme.md) | [System](../../../docs/readme.md)

Use the creation procedures to define jobs and schedules, the lifecycle procedures to operate on existing service jobs, and the conversion functions to inspect schedule definitions before applying them. Each reference explains its inputs and results and links to the SQL source. See [usage](../usage.md) for a complete workflow and [architecture](../architecture.md) for how Jobs connects to SQL Server Agent.

| Object | Documentation | Definition |
| --- | --- | --- |
| `z.fn_CleanseScheduleParameter` | [Reference](z.fn_CleanseScheduleParameter.md) | [SQL](../../modules/1010%20Functions/z.fn_CleanseScheduleParameter.sql) |
| `z.fn_FromSQLAgentSchedule` | [Reference](z.fn_FromSQLAgentSchedule.md) | [SQL](../../modules/1020%20Functions/z.fn_FromSQLAgentSchedule.sql) |
| `z.fn_GetJobIDFromJobName` | [Reference](supporting-objects.md#zfn_getjobidfromjobname) | [SQL](../../modules/1010%20Functions/z.fn_GetJobIDFromJobName.sql) |
| `z.fn_GetScheduleNamePrefix` | [Reference](z.fn_GetScheduleNamePrefix.md) | [SQL](../../modules/1010%20Functions/z.fn_GetScheduleNamePrefix.sql) |
| `z.fn_GetServiceJobID` | [Reference](supporting-objects.md#zfn_getservicejobid) | [SQL](../../modules/1010%20Functions/z.fn_GetServiceJobID.sql) |
| `z.fn_GetServiceJobName` | [Reference](supporting-objects.md#zfn_getservicejobname) | [SQL](../../modules/1010%20Functions/z.fn_GetServiceJobName.sql) |
| `z.fn_IsSQLAgentRunning` | [Reference](supporting-objects.md#zfn_issqlagentrunning) | [SQL](../../modules/1010%20Functions/z.fn_IsSQLAgentRunning.sql) |
| `z.fn_IsSQLJobRunning` | [Reference](supporting-objects.md#zfn_issqljobrunning) | [SQL](../../modules/1010%20Functions/z.fn_IsSQLJobRunning.sql) |
| `z.fn_ParseScheduleName` | [Reference](z.fn_ParseScheduleName.md) | [SQL](../../modules/1020%20Functions/z.fn_ParseScheduleName.sql) |
| `z.fn_ResourceSQLScheduleOperation` | [Reference](supporting-objects.md#zfn_resourcesqlscheduleoperation) | [SQL](../../modules/1010%20Functions/z.fn_ResourceSQLScheduleOperation.sql) |
| `z.fn_SQLAgentScheduleTimeToTime` | [Reference](supporting-objects.md#zfn_sqlagentscheduletimetotime) | [SQL](../../modules/1010%20Functions/z.fn_SQLAgentScheduleTimeToTime.sql) |
| `z.fn_ToSQLAgentSchedule` | [Reference](z.fn_ToSQLAgentSchedule.md) | [SQL](../../modules/1020%20Functions/z.fn_ToSQLAgentSchedule.sql) |
| `z.fn_ValidateScheduleParameter` | [Reference](z.fn_ValidateScheduleParameter.md) | [SQL](../../modules/1010%20Functions/z.fn_ValidateScheduleParameter.sql) |
| `z.fn_WorkerPoolIsParentActive` | [Architecture](../architecture.md#worker-pools) | [SQL](../../modules/1020%20Functions/z.fn_WorkerPoolIsParentActive.sql) |
| `z.fn_WorkerPoolParentContext` | [Architecture](../architecture.md#worker-pools) | [SQL](../../modules/1010%20Functions/z.fn_WorkerPoolParentContext.sql) |
| `z.usp_CreateSchedule` | [Reference](z.usp_CreateSchedule.md) | [SQL](../../modules/1070%20Procedures/z.usp_CreateSchedule.sql) |
| `z.usp_CreateServiceJob` | [Reference](z.usp_CreateServiceJob.md) | [SQL](../../modules/1070%20Procedures/z.usp_CreateServiceJob.sql) |
| `z.usp_DisableServiceJob` | [Reference](z.usp_DisableServiceJob.md) | [SQL](../../modules/1070%20Procedures/z.usp_DisableServiceJob.sql) |
| `z.usp_EnableServiceJob` | [Reference](z.usp_EnableServiceJob.md) | [SQL](../../modules/1070%20Procedures/z.usp_EnableServiceJob.sql) |
| `z.usp_GetJobStatus` | [Reference](z.usp_GetJobStatus.md) | [SQL](../../modules/1070%20Procedures/z.usp_GetJobStatus.sql) |
| `z.usp_RemoveOrphanedSchedule` | [Reference](z.usp_RemoveOrphanedSchedule.md) | [SQL](../../modules/1070%20Procedures/z.usp_RemoveOrphanedSchedule.sql) |
| `z.usp_RemoveServiceJob` | [Reference](z.usp_RemoveServiceJob.md) | [SQL](../../modules/1070%20Procedures/z.usp_RemoveServiceJob.sql) |
| `z.usp_StartServiceJob` | [Reference](z.usp_StartServiceJob.md) | [SQL](../../modules/1070%20Procedures/z.usp_StartServiceJob.sql) |
| `z.usp_StopServiceJob` | [Reference](z.usp_StopServiceJob.md) | [SQL](../../modules/1070%20Procedures/z.usp_StopServiceJob.sql) |
| `z.usp_WorkerPoolCleanup` | [Architecture](../architecture.md#worker-pools) | [SQL](../../modules/1070%20Procedures/z.usp_WorkerPoolCleanup.sql) |
| `z.usp_WorkerPoolExecutor` | [Architecture](../architecture.md#worker-pools) | [SQL](../../modules/1070%20Procedures/z.usp_WorkerPoolExecutor.sql) |
| `z.usp_WorkerPoolGetNames` | [Architecture](../architecture.md#worker-pools) | [SQL](../../modules/1070%20Procedures/z.usp_WorkerPoolGetNames.sql) |
| `z.usp_WorkerPoolStart` | [Architecture](../architecture.md#worker-pools) | [SQL](../../modules/1070%20Procedures/z.usp_WorkerPoolStart.sql) |
| `z.usp_WorkerPoolWait` | [Architecture](../architecture.md#worker-pools) | [SQL](../../modules/1070%20Procedures/z.usp_WorkerPoolWait.sql) |
| `z.v_ServiceJobs` | [Reference](supporting-objects.md#zv_servicejobs) | [SQL](../../modules/1020%20Views/z.v_ServiceJobs.sql) |
| `z.v_ServiceJobsWithSchedule` | [Reference](supporting-objects.md#zv_servicejobswithschedule) | [SQL](../../modules/1020%20Views/z.v_ServiceJobsWithSchedule.sql) |
