# z.usp_MoveTableCutover

[CopyMoveSwap](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_MoveTableCutover.sql)

## Purpose and behavior

Performs lossless online cutover of a single prepared table or an entire multi-table swap publication inside a caller-initiated transaction.

Execution flow:

1. When `@ShowPlan = 0`, validates `@@trancount > 0` and that the session isolation level is `READ COMMITTED` (including RCSI), `REPEATABLE READ`, or `SERIALIZABLE` (`READ UNCOMMITTED` and `SNAPSHOT` are rejected so pre-lock online drains cannot read uncommitted rows and pinned transaction-level snapshots cannot hide rows committed before `TABLOCKX`).
2. Validates readiness on every targeted config: `Param5 = 'Prepared'`, `IsInitializationCompleted = 1`, `ErrorCount = 0`, `CurrentError is null`, `EndDate is not null`, and a Change Tracking watermark (`Param4`) not older than `change_tracking_min_valid_version`.
3. Acquires transaction-scoped `z.Sync:<ConfigID>` semaphores (`@LockTimeout = -1`) in deterministic `ConfigID` order to wait for any in-flight Sync ticks to finish, then re-validates settled `z.SyncProgress` state.
4. Runs up to `@FinalSyncIterations` pre-lock online drain delta passes via `z.usp_SyncOne` (skipping configs already at `change_tracking_current_version()` and stopping early when a pass delivers `0` rows).
5. Acquires the shared per-database `z.usp_SwapTable` applock (`@LockTimeout = 0`) and deterministic `object_id`-ordered `TABLOCKX, HOLDLOCK` across all sources, replacements, and external FK tables, then executes one final guaranteed delta pass via `z.usp_SyncOne` under those locks.
6. Copies object/column permissions and explicit ownership onto each replacement that has explicit ownership or `class = 1` permissions via [`z.usp_CopyObjectPermission`](../../../010-Security/docs/reference/z.usp_CopyObjectPermission.md) (`@ReplaceExisting = 1`), skipping no-op calls when neither source nor replacement has them.
7. Swaps the table(s) via [z.usp_SwapTable](z.usp_SwapTable.md) (1 table) or [z.usp_SwapTables](z.usp_SwapTables.md) (multi-table batch), drops temporary `v_<Replacement>_z_Interface` view(s) and triggers, disables `z.SyncConfig` (`IsActive = 0`), updates `z.SyncProgress` (`Param5 = N'Swapped'`, `Param6` = retained backup table name or `null`), and sets `@BackupTables`.

## Parameters and defaults

```text
@PublicationID int = null
@PublicationName nvarchar(128) = null
@TableName nvarchar(max) = null
@ConfigID int = null
@BackupTableName nvarchar(128) = null
@BackupTables nvarchar(max) = null output
@DropBackupTable bit = 0
@WithCheck bit = 1
@FinalSyncIterations int = 3
@ShowPlan bit = 0
```

- `@PublicationID`: Target publication ID.
- `@PublicationName`: Target publication name.
- `@TableName`: Optional source table filter (one- or two-part name) to cut over one table or uniquely target a prepared table.
- `@ConfigID`: Direct `z.SyncConfig.ConfigID` selector.
- `@BackupTableName`: Optional custom unqualified backup table name when cutting over a single table (rejected when targeting multiple tables).
- `@BackupTables`: Optional `OUTPUT`. Returns a JSON array (`[{"TableName", "Replacement", "BackupTableName"}, ...]`) containing each swapped pair and its resolved backup table name.
- `@DropBackupTable`: Passed to `z.usp_SwapTable` / `z.usp_SwapTables`. When `0` (default), retained backup table names are recorded in `z.SyncProgress.Param6`; when `1`, backup tables are dropped in the swap transaction and `Param6` is `null`.
- `@WithCheck`: Passed to `z.usp_SwapTable` / `z.usp_SwapTables` (`1` default validates originally trusted enabled CHECK and FK constraints with `WITH CHECK`; `0` recreates all with `WITH NOCHECK`).
- `@FinalSyncIterations`: Maximum pre-lock online drain delta passes before acquiring `TABLOCKX` (`3` default; stops early when a pass delivers `0` rows; `0` skips pre-lock drain passes and relies solely on the final locked delta pass).
- `@ShowPlan`: When `1`, validates readiness, populates `@BackupTables`, and returns the ordered cutover plan (`Ordinal`, `PartName`, `Definition`) without acquiring locks or modifying data.

## Results and side effects

- When `@ShowPlan = 0`: returns no result set, populates `@BackupTables`, performs the cutover inside the caller's transaction, drops temporary interface views, and marks targeted configs `IsActive = 0`, `Param5 = N'Swapped'`.
- When `@ShowPlan = 1`: returns one result set (`Ordinal`, `PartName`, `Definition`) and populates `@BackupTables` without locking or mutating state.
- Throws error `50000` if called outside a transaction or under `READ UNCOMMITTED` / `SNAPSHOT` isolation (`@ShowPlan = 0`), if any config is not ready or has an expired Change Tracking watermark, if `@BackupTableName` is supplied for a multi-table cutover, or if another swap holds `z.usp_SwapTable`.

## Transactions, permissions, and limits

- **Transaction ownership**: Sets `NOCOUNT, XACT_ABORT ON`. Requires an active caller-initiated transaction (`@@trancount > 0`) when `@ShowPlan = 0`, uses an internal `SAVE TRANSACTION` (`z_usp_MoveTableCutover`), and never opens, commits, or rolls back the outer transaction.
- **Isolation level**: Requires `READ COMMITTED`, `REPEATABLE READ`, or `SERIALIZABLE` when `@ShowPlan = 0`.
- **Blocking and lock timeout**: Does not accept lock-timeout parameters or modify `SET LOCK_TIMEOUT`. If concurrent sessions may block `TABLOCKX`, callers may optionally run [`z.usp_RemoveBlocker`](../../../docs/reference/z.usp_RemoveBlocker.md) immediately before `BEGIN TRAN` in the same batch (requires SQL Server Agent and terminates blocking user sessions).
- **Indexed views**: Tables referenced by `WITH SCHEMABINDING` indexed views must have those indexed views dropped beforehand and recreated afterward inside the same caller transaction around `z.usp_MoveTableCutover`.
- **Permissions**: Requires all swap permissions from [z.usp_SwapTable](z.usp_SwapTable.md) / [z.usp_SwapTables](z.usp_SwapTables.md), plus `EXECUTE` on `z.usp_SyncOne`, `z.usp_CopyObjectPermission`, and `z.usp_AcquireSemaphore`, and update permissions on `z.SyncConfig` and `z.SyncProgress`.

## Example

```sql
declare @BackupTables nvarchar(max);

begin try
	begin tran;
	exec z.usp_MoveTableCutover
		@PublicationName = N'RebuildOrders',
		@BackupTables = @BackupTables output,
		@DropBackupTable = 0,
		@WithCheck = 1;
	commit;
end try
begin catch
	if @@trancount > 0 rollback;
	throw;
end catch;

select @BackupTables BackupTables;
```

## Dependencies

`z.SyncConfig`, `z.SyncConnection`, `z.SyncFilter`, `z.SyncProgress`, `z.SyncPublication`, `z.usp_AcquireSemaphore`, `z.usp_CopyObjectPermission`, `z.usp_SwapTable`, `z.usp_SwapTables`, `z.usp_SyncOne`.
