# z.fn_IsSQLJobRunning

[Jobs](../readme.md) | [Reference](readme.md) | [Source](../../modules/1010%20Functions/z.fn_IsSQLJobRunning.sql)

## Purpose and behavior

Checks whether a specific SQL Server Agent job currently has a visible local T-SQL job-step session in `sys.dm_exec_sessions`. Use it directly in queries or control flow when you need a scalar `bit` running check rather than the full `sp_help_job` result set from [z.usp_GetJobStatus](z.usp_GetJobStatus.md).

The function converts `@JobID` through `binary(16)` with hex style `1` to match SQL Agent's native GUID byte order inside `program_name` (`SQLAgent - TSQL JobStep (Job 0x<32 hex digits> : Step %)`).

## Parameters and defaults

```text
@JobID uniqueidentifier
```

- `@JobID`: Native SQL Server Agent `job_id`.

## Results and side effects

Returns `bit` (scalar). No writes or side effects.

- Returns `1` when a visible local session has a matching `SQLAgent - TSQL JobStep (Job 0x... : Step %)` `program_name` (including waiting, blocked, or sleeping sessions).
- Returns `0` otherwise, including when `@JobID` is `NULL`.

## Transactions, permissions, and limits

- **Local T-SQL step-session observation only**: Does not consult `msdb` job metadata or job history. It returns `0` for non-T-SQL steps (CmdExec, PowerShell, SSIS), remote execution, or brief gaps between steps when no T-SQL step session is active.
- **Session visibility**: No permission elevation is performed. Seeing other sessions requires `VIEW SERVER STATE` on SQL Server 2019 or `VIEW SERVER PERFORMANCE STATE` on SQL Server 2022 and later. See Microsoft's [sys.dm_exec_sessions reference](https://learn.microsoft.com/en-us/sql/relational-databases/system-dynamic-management-views/sys-dm-exec-sessions-transact-sql).
- Application names are client-supplied; this check is not an execution-ownership or security boundary.

## Example

```sql
select	j.job_id JobID,
		j.name JobName,
		z.fn_IsSQLJobRunning(j.job_id) IsRunning
from msdb.dbo.sysjobs j;
```

## Dependencies

`sys.dm_exec_sessions`.
