# z.fn_IsSQLAgentRunning

[Jobs](../readme.md) | [Reference](readme.md) | [Source](../../modules/1010%20Functions/z.fn_IsSQLAgentRunning.sql)

## Purpose and behavior

Checks whether any currently visible session in `sys.dm_exec_sessions` has a `program_name` matching `%SQLAgent%`. Use it as a lightweight T-SQL indication that SQL Server Agent is connected to the instance (for example, before starting WorkerPool Agent jobs).

## Parameters and defaults

None.

## Results and side effects

Returns `int` (scalar). No writes or side effects.

- Returns `1` when at least one visible session has `program_name like '%SQLAgent%'`.
- Returns `0` otherwise.

## Transactions, permissions, and limits

- Read-only scalar function; does not start the SQL Server Agent service and does not elevate permissions.
- **Session visibility**: Observing sessions other than the caller's own requires `VIEW SERVER STATE` on SQL Server 2019 or `VIEW SERVER PERFORMANCE STATE` on SQL Server 2022 and later. Without that permission, this function returns `0` even when SQL Server Agent is running.
- This is a session-based indication, not a Windows/Linux service-control check or job-history query.

## Example

```sql
select z.fn_IsSQLAgentRunning() IsAgentRunning;
```

## Dependencies

`sys.dm_exec_sessions`.
