# z.v_ServiceJobs

[Jobs](../readme.md) | [Reference](readme.md) | [Source](../../modules/1020%20Views/z.v_ServiceJobs.sql)

## Purpose and behavior

Lists visible SQL Server Agent jobs from `msdb.dbo.sysjobs` along with their enabled state, detected execution state, whether each job belongs to the current database's Schema Z prefix (`z_(DatabaseName)_`), and its unprefixed `ServiceName`.

Filter on `IszServiceJob = 1` to see only service jobs owned by the current database.

## Columns and defaults

| Column | Type | Meaning |
| --- | --- | --- |
| `JobID` | `uniqueidentifier` | Native `msdb.dbo.sysjobs.job_id`. |
| `JobName` | `sysname` | Full SQL Agent job name (`msdb.dbo.sysjobs.name`). |
| `Description` | `nvarchar(512)` | SQL Agent job description. |
| `IsActive` | `tinyint` | Native `msdb.dbo.sysjobs.enabled` flag (`1` = enabled, `0` = disabled). |
| `IsExecuting` | `int` | `1` when a visible session in `sys.dm_exec_sessions` has a `program_name` matching `SQLAgent%0x<job_id>%`, otherwise `0`. |
| `IszServiceJob` | `int` | `1` when `JobName` starts with `z_(DatabaseName)_` for the current database, otherwise `0`. |
| `ServiceName` | `nvarchar(128)` | Unprefixed service name when `IszServiceJob = 1`, otherwise `NULL`. |

## Constraints and operational limits

- Read-only view; does not elevate permissions.
- Job visibility depends on the caller's `msdb.dbo.sysjobs` permissions, and `IsExecuting` requires `VIEW SERVER STATE` (SQL Server 2019) or `VIEW SERVER PERFORMANCE STATE` (SQL Server 2022+) to observe sessions owned by other logins.
- `IsExecuting` is a session `program_name` observation rather than a job-history check; non-T-SQL steps or gaps between steps can report `0`.

## Example

```sql
select	JobID, JobName, ServiceName, IsActive, IsExecuting
from z.v_ServiceJobs
where IszServiceJob = 1
order by ServiceName;
```

## Dependencies

`msdb.dbo.sysjobs`, `sys.dm_exec_sessions`.
