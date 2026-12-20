# z.fn_WorkerPoolParentContext

[Jobs](../readme.md) | [Reference](readme.md) | [Source](../../modules/1010%20Functions/z.fn_WorkerPoolParentContext.sql)

## Purpose and behavior

Builds the 63-byte `varbinary(128)` `CONTEXT_INFO` marker that binds a WorkerPool `@ActionID` to the currently executing SQL request's exact `(session_id, request_id, start_time)` tuple from `sys.dm_exec_requests`.

[z.usp_WorkerPoolGetNames](z.usp_WorkerPoolGetNames.md) and [z.usp_WorkerPoolStart](z.usp_WorkerPoolStart.md) assign this value with `SET CONTEXT_INFO` so worker jobs and cleanup can verify that the originating parent request is still active via [z.fn_WorkerPoolIsParentActive](z.fn_WorkerPoolIsParentActive.md).

## Parameters and defaults

```text
@ActionID uniqueidentifier
```

- `@ActionID`: WorkerPool action identifier allocated by `z.usp_WorkerPoolGetNames`.

## Results and side effects

Returns `varbinary(128)` (scalar). No writes or side effects.

- Concatenates `'z.WorkerPool:' + convert(char(36), @ActionID)` (49 bytes), `convert(binary(2), r.session_id)`, `convert(binary(4), r.request_id)`, and `convert(binary(8), r.start_time)` (total 63 bytes) for `r.session_id = @@spid and r.request_id = current_request_id()`.
- Returns `NULL` if `@ActionID` is `NULL` or the current request row is not visible.

## Transactions, permissions, and limits

- Read-only scalar function; reads only the caller's own request in `sys.dm_exec_requests`.
- Binding to `(session_id, request_id, start_time)` prevents a reused session or a subsequent batch on the same connection from being mistaken for the original parent request.

## Example

```sql
declare @ActionID uniqueidentifier = newid();
select z.fn_WorkerPoolParentContext(@ActionID) ParentContext;
```

## Dependencies

`sys.dm_exec_requests`.
