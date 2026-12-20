# z.usp_RemoveBlocker

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_RemoveBlocker.sql)

## Purpose and behavior

Starts a background SQL Agent job that repeatedly terminates user sessions (`is_user_process = 1`) blocking the connection that called it. Use it only for administrative operations where ending blocking sessions is explicitly intended, because terminating those sessions rolls back their active work.

The helper returns immediately without waiting for the background worker to start or finish, allowing the calling session to proceed with its blocking-sensitive statement (such as a schema change) while the worker watches `sys.dm_exec_requests` and `sys.dm_exec_sessions`.

Generated artifacts and lifecycle:

1. Verifies that the caller is not inside an open transaction (`@@trancount = 0`) and that SQL Server Agent is running via [z.fn_IsSQLAgentRunning](../../010-Jobs/docs/reference/z.fn_IsSQLAgentRunning.md).
2. Builds the shared name `##usp_RemoveBlocker_<CallerSPID>` for both the global temporary worker procedure and the SQL Agent service job.
3. If no job with that name exists yet (checked via [z.fn_GetServiceJobID](../../010-Jobs/docs/reference/z.fn_GetServiceJobID.md)), creates the global temporary procedure, registers the SQL Agent job via [z.usp_CreateServiceJob](../../010-Jobs/docs/reference/z.usp_CreateServiceJob.md) with `@DeleteAfterExecution = 3` (delete job on completion regardless of outcome) and `@Frequency = 'Daily'`, and starts it via [z.usp_StartServiceJob](../../010-Jobs/docs/reference/z.usp_StartServiceJob.md).
4. The worker polls every 10 milliseconds for a user session blocking `<CallerSPID>` (excluding `<CallerSPID>` itself) and executes `KILL <BlockingSessionID>`, swallowing any exceptions from `KILL`.
5. When no blocker is found and `<CallerSPID>` has had no active request in `sys.dm_exec_requests` after approximately 2 seconds, the worker exits its loop and drops `##usp_RemoveBlocker_<CallerSPID>`.

## Parameters and defaults

None.

## Results and side effects

No result set.

- Throws error `50000` if `@@trancount > 0` (`z.usp_RemoveBlocker must not be executed within a transaction.`) or if SQL Agent is not running (`SQL Agent is not running.`).
- If a service job named `##usp_RemoveBlocker_<CallerSPID>` already exists, the call is a no-op.
- Creates a global temporary procedure `##usp_RemoveBlocker_<CallerSPID>`, creates and starts a matching self-deleting SQL Agent job, and terminates user sessions blocking the caller.

## Transactions, permissions, and limits

- **Transactions**: Sets `nocount, xact_abort on` and starts no transaction. Must be called outside any open transaction.
- **Intrusive operation**: Terminates blocking user sessions across the entire SQL Server instance — there is no dry-run mode, database filter, cancellation interface, or maximum-runtime timeout. Terminated sessions roll back their uncommitted work and can disrupt unrelated application activity.
- **Session ID reuse**: The worker tracks numeric `@@spid`, not an immutable connection identity. If the calling session disconnects and SQL Server reuses that SPID before the worker stops, the worker could protect the new session.
- **Partial failure cleanup**: Creating the global temporary procedure, creating the Agent job, and starting the job are separate operations. A failure in a later step, or a worker job that never starts or terminates unexpectedly, can leave `##usp_RemoveBlocker_<CallerSPID>` behind.
- **Permissions**: The caller and SQL Agent job execution context need permission to create/drop global temporary procedures, manage and start SQL Agent jobs (`msdb`), query `sys.dm_exec_requests` and `sys.dm_exec_sessions` (`VIEW SERVER STATE`), and execute `KILL` (`ALTER ANY CONNECTION`). Defining the procedure does not grant these rights.

## Example

```sql
-- Start the background blocker watcher before running a schema change
exec z.usp_RemoveBlocker;

alter table dbo.LargeTable add ProcessedFlag bit not null constraint DF_LargeTable_ProcessedFlag default (0);
```

## Dependencies

[z.fn_IsSQLAgentRunning](../../010-Jobs/docs/reference/z.fn_IsSQLAgentRunning.md), [z.fn_GetServiceJobID](../../010-Jobs/docs/reference/z.fn_GetServiceJobID.md), [z.usp_CreateServiceJob](../../010-Jobs/docs/reference/z.usp_CreateServiceJob.md), [z.usp_StartServiceJob](../../010-Jobs/docs/reference/z.usp_StartServiceJob.md), `sys.dm_exec_requests`, `sys.dm_exec_sessions`.
