# z.usp_UpdateSyncProgress

[Sync](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_UpdateSyncProgress.sql)

## Purpose and behavior

Creates or updates the runtime progress row for `@ConfigID` in `z.SyncProgress`, tracking run timestamps, batch and row counts, watermark checkpoints (`Param3`–`Param6`), initialization state, session/host metadata, and error history. `z.usp_SyncOne` calls it at start, completion, and failure, and `z.usp_SyncCopy` calls it after each non-empty batch.

Behavior depends on which parameters are supplied:

- **Start of run** (`@StartDate is not null`): Resets `StartDate`, clears `EndDate` and `SyncHistoryID`, resets `BatchCount` and `TotalRows` to `0`, and records session, host, application, and login metadata. If `@EndDate`, `@Error`, `@BatchCount`, `@TotalRows`, and `@IsInitializationCompleted` are all `null` and `@SaveParameters = 0`, the procedure returns immediately without modifying checkpoints or error columns.
- **Batch progress** (`@BatchCount` or `@TotalRows` supplied without `@EndDate` or `@Error`): Updates `BatchCount` and `TotalRows` while preserving checkpoints and error fields.
- **Mid-run watermark checkpoint** (`@SaveParameters = 1` with `@Error is null` and `@EndDate is null`): Persists `@Param3`–`@Param6` (applying the same built-in empty-upper-bound coalescing as completion) and optional `@BatchCount`/`@TotalRows` while keeping `EndDate` null (`Status = 'Running'`) and leaving `IsInitializationCompleted` unchanged.
- **Successful completion** (`@EndDate is not null and @Error is null`): Writes `@Param3`–`@Param6` and `@IsInitializationCompleted` (when non-null), clears `FirstErrorDate`, `CurrentErrorDate`, and `CurrentError`, and resets `ErrorCount` to `0` while keeping `LastError` for history. For built-in filters `Identity`, `Field`, and `Back5MinuteForward1Hour`, coalesces a `null` `@Param4` to `@Param3` (and for `Back5MinuteForward1Hour`, coalesces a `null` `@Param6` to `@Param5`) so an empty upper bound preserves the prior checkpoint.
- **Failure** (`@Error is not null`): Leaves `Param3`–`Param6` and `IsInitializationCompleted` unchanged, sets `EndDate` (to `@EndDate` or `sysdatetime()`), records `CurrentError`, `LastError`, and `CurrentErrorDate`, sets `FirstErrorDate` when starting a new error streak, and increments `ErrorCount` (starting at `1` if `CurrentError` was previously `null`).

## Parameters and defaults

```text
@ConfigID int
@Param3 sql_variant = null
@Param4 sql_variant = null
@Param5 sql_variant = null
@Param6 sql_variant = null
@BatchCount int = null
@TotalRows bigint = null
@StartDate datetime2(7) = null
@EndDate datetime2(7) = null
@Error nvarchar(max) = null
@SourceSessionID int = null
@TargetSessionID int = null
@HostName nvarchar(128) = null
@IsInitializationCompleted bit = null
@SaveParameters bit = 0
```

- `@HostName`: Defaults to `host_name()` on initial insert or start-of-run update, and preserves the existing value on later updates when `null`.

## Results and side effects

No result set. Inserts a row into `z.SyncProgress` if none exists for `@ConfigID`, then updates it according to the call mode. Always updates `ApplicationName` (`app_name()`) and `LoginName` (`system_user`).

## Transactions, permissions, and limits

Sets `nocount, xact_abort on` and starts no explicit transaction. Callers recording failures inside a `CATCH` block should ensure any failed outer transaction has been rolled back first.

Requires `SELECT`, `INSERT`, and `UPDATE` on `z.SyncProgress`, plus `SELECT` on `z.SyncConfig` and `z.SyncFilter` when completing successfully.

## Example

```sql
-- Record run start
exec z.usp_UpdateSyncProgress
	@ConfigID = 10,
	@StartDate = '2026-01-15T10:00:00',
	@SourceSessionID = @@spid,
	@TargetSessionID = @@spid;

-- Record successful completion
exec z.usp_UpdateSyncProgress
	@ConfigID = 10,
	@Param3 = 100,
	@Param4 = 250,
	@EndDate = '2026-01-15T10:00:02',
	@IsInitializationCompleted = 1;
```

## Dependencies

`z.SyncProgress`, `z.SyncConfig`, `z.SyncFilter`.
