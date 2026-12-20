# z.usp_WorkerPoolWait

[Jobs](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_WorkerPoolWait.sql)

## Purpose and behavior

Waits until all temporary SQL Server Agent worker jobs created for `@ActionID` across all groups have completed, clears `CONTEXT_INFO`, and calls [z.usp_WorkerPoolCleanup](z.usp_WorkerPoolCleanup.md).

[z.usp_WorkerPoolStart](z.usp_WorkerPoolStart.md) calls this procedure automatically when `@Wait = 1`. Call it directly after launching one or more groups with `@Wait = 0`.

Polling logic:

1. Looks for `msdb.dbo.sysjobs` rows matching `z_(<DatabaseName>)_WorkerPool_<32 hex digits>_*` (binary prefix comparison across all groups).
2. If any matching jobs exist, waits 1 second and then polls every 1 second until either all matching jobs have self-deleted or none report [z.fn_IsSQLJobRunning](z.fn_IsSQLJobRunning.md) `= 1` across **three consecutive** 1-second checks.
3. Clears `CONTEXT_INFO` (`set context_info 0x`) and runs `z.usp_WorkerPoolCleanup @ActionID = @ActionID`.

## Parameters and defaults

```text
@ActionID uniqueidentifier
```

- `@ActionID`: Action identifier whose worker jobs to wait on. Must not be `NULL`.

## Results and side effects

No result set.

- Blocks the calling request until all matching worker jobs finish (or are idle for three consecutive 1-second checks).
- Clears `CONTEXT_INFO` and runs best-effort cleanup for `@ActionID` both on normal completion and in `catch` before rethrowing.
- Throws error `50000` if called inside an open transaction (`@@trancount > 0`), with `IMPLICIT_TRANSACTIONS` enabled, or with `@ActionID is null`.

## Transactions, permissions, and limits

- **Autocommit required**: Must run with `@@trancount = 0` and `IMPLICIT_TRANSACTIONS OFF`.
- **Session visibility**: Relies on [z.fn_IsSQLJobRunning](z.fn_IsSQLJobRunning.md), which requires `VIEW SERVER STATE` (SQL Server 2019) or `VIEW SERVER PERFORMANCE STATE` (SQL Server 2022+) to observe worker Agent sessions, plus `SELECT` on `msdb.dbo.sysjobs`.
- Does not inspect or rethrow errors that occurred inside individual task procedures.

## Example

```sql
exec z.usp_WorkerPoolWait @ActionID = @ActionID;
```

## Dependencies

[z.fn_IsSQLJobRunning](z.fn_IsSQLJobRunning.md), [z.usp_WorkerPoolCleanup](z.usp_WorkerPoolCleanup.md), `msdb.dbo.sysjobs`.
