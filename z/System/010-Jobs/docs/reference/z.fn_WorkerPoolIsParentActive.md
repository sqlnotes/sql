# z.fn_WorkerPoolIsParentActive

[Jobs](../readme.md) | [Reference](readme.md) | [Source](../../modules/1020%20Functions/z.fn_WorkerPoolIsParentActive.sql)

## Purpose and behavior

Checks whether the parent SQL request that started a WorkerPool action is still actively executing in `sys.dm_exec_requests`.

[z.usp_WorkerPoolExecutor](z.usp_WorkerPoolExecutor.md) calls this function before claiming and before running each task so workers stop promptly if the parent request finishes, fails, or is cancelled. [z.usp_WorkerPoolCleanup](z.usp_WorkerPoolCleanup.md) calls it to avoid removing jobs or task procedures belonging to an in-flight action.

## Parameters and defaults

```text
@ActionID uniqueidentifier
```

- `@ActionID`: WorkerPool action identifier to check.

## Results and side effects

Returns `bit` (scalar). No writes or side effects.

- Returns `1` when an active request in `sys.dm_exec_requests` has a 63-byte `context_info` matching `'z.WorkerPool:' + convert(char(36), @ActionID)` followed by that request's own `(session_id, request_id, start_time)`.
- Returns `0` otherwise, including when `@ActionID` is `NULL`.

## Transactions, permissions, and limits

- Read-only scalar function; does not elevate permissions.
- **Server-state visibility**: When called from a worker Agent job or cleanup session, observing the parent request in `sys.dm_exec_requests` requires `VIEW SERVER STATE` on SQL Server 2019 or `VIEW SERVER PERFORMANCE STATE` on SQL Server 2022 and later. Without this permission, workers see `0` and exit without claiming tasks.
- Because the check compares `r.context_info` against the exact 63-byte value bound to `r.session_id`, `r.request_id`, and `r.start_time`, modifying `CONTEXT_INFO` on the parent request causes workers to treat the parent as inactive and stop.

## Example

```sql
declare @ActionID uniqueidentifier = '11111111-1111-1111-1111-111111111111';
select z.fn_WorkerPoolIsParentActive(@ActionID) IsParentActive;
```

## Dependencies

`sys.dm_exec_requests`.
