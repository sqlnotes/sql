# z.v_ServiceJobsWithSchedule

[Jobs](../readme.md) | [Reference](readme.md) | [Source](../../modules/1020%20Views/z.v_ServiceJobsWithSchedule.sql)

## Purpose and behavior

Lists one row per attached SQL Server Agent schedule for the current database's Schema Z service jobs (`IszServiceJob = 1`), combining [z.v_ServiceJobs](z.v_ServiceJobs.md) with `msdb.dbo.sysjobschedules`, `msdb.dbo.sysschedules`, and [z.fn_FromSQLAgentSchedule](z.fn_FromSQLAgentSchedule.md).

Service jobs with no attached schedule are omitted. If `z.fn_FromSQLAgentSchedule` returns no description for an attached schedule, the attachment row still appears with `ScheduleDescription = NULL`.

## Columns and defaults

| Column | Type | Meaning |
| --- | --- | --- |
| `JobID` | `uniqueidentifier` | Native SQL Agent `job_id` from `z.v_ServiceJobs`. |
| `JobName` | `sysname` | Full SQL Agent job name. |
| `Description` | `nvarchar(512)` | SQL Agent job description. |
| `IsActive` | `tinyint` | Native `enabled` flag (`1` = enabled, `0` = disabled). |
| `IsExecuting` | `int` | `1` when a visible Agent session matches the job ID, otherwise `0`. |
| `IszServiceJob` | `int` | Always `1` (view filters to the current database's service jobs). |
| `ServiceName` | `nvarchar(128)` | Unprefixed service name. |
| `ScheduleID` | `int` | Native `msdb.dbo.sysschedules.schedule_id`. |
| `ScheduleDescription` | `nvarchar(max)` | Human-readable schedule summary from `z.fn_FromSQLAgentSchedule`, or `NULL` if unavailable. |

## Constraints and operational limits

- Read-only view; inherits all `msdb` and `sys.dm_exec_sessions` visibility requirements from [z.v_ServiceJobs](z.v_ServiceJobs.md), plus `SELECT` access to `msdb.dbo.sysjobschedules` and `msdb.dbo.sysschedules`.
- Unscheduled service jobs (including temporary WorkerPool jobs) do not appear in this view; query `z.v_ServiceJobs` instead.

## Example

```sql
select	JobID, ServiceName, IsActive, ScheduleID, ScheduleDescription
from z.v_ServiceJobsWithSchedule
order by ServiceName, ScheduleID;
```

## Dependencies

[z.v_ServiceJobs](z.v_ServiceJobs.md), [z.fn_FromSQLAgentSchedule](z.fn_FromSQLAgentSchedule.md), `msdb.dbo.sysjobschedules`, `msdb.dbo.sysschedules`.
