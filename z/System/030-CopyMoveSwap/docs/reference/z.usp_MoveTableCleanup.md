# z.usp_MoveTableCleanup

[CopyMoveSwap](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_MoveTableCleanup.sql)

## Purpose and behavior

Removes temporary Sync swap artifacts (and optionally retained post-cutover backup tables) and disables finished or cancelled Swap metadata inside a caller-initiated transaction without deleting publication/config history or disabling Change Tracking or CDC.

Execution flow:

1. Resolves targeted configs and publication(s) from `@PublicationID`, `@PublicationName`, `@TableName`, or `@ConfigID`.
2. When `@ShowPlan = 0`, requires `@@trancount > 0` and acquires transaction-scoped `z.Sync:<ConfigID>` semaphores (`@LockTimeout = -1`) in deterministic `ConfigID` order to wait for any in-flight Sync ticks to finish.
3. For configs still in `Param5 = 'Prepared'`: drops temporary `v_<Replacement>_z_Interface` views/triggers and unswapped shadow tables (`Param2`), sets `z.SyncConfig.IsActive = 0`, and sets `z.SyncProgress.Param5 = N'Cancelled'`.
4. For configs in `Param5 = 'Swapped'` when `@DropBackupTable = 1`: drops any existing retained backup table recorded in `z.SyncProgress.Param6` and clears `Param6`.
5. Disables `z.SyncPublication` (`IsActive = 0`) when targeting the whole publication or when no active configs remain.

## Parameters and defaults

```text
@PublicationID int = null
@PublicationName nvarchar(128) = null
@TableName nvarchar(max) = null
@ConfigID int = null
@DropBackupTable bit = 0
@ShowPlan bit = 0
```

- `@PublicationID`: Target publication ID.
- `@PublicationName`: Target publication name.
- `@TableName`: Optional source table filter (one- or two-part name) or single-table selector.
- `@ConfigID`: Direct `z.SyncConfig.ConfigID` selector.
- `@DropBackupTable`: When `1`, drops any existing retained backup table recorded in `z.SyncProgress.Param6` for configs where `Param5 = 'Swapped'`, and clears `Param6`. Ignored for unswapped `'Prepared'` or `'Cancelled'` configs (`0` default).
- `@ShowPlan`: When `1`, returns the ordered cleanup plan (`Ordinal`, `PartName`, `Definition`) without acquiring locks or modifying objects or metadata (`0` default).

## Results and side effects

- When `@ShowPlan = 0`: returns no result set, drops eligible temporary/backup objects, and disables targeted configs and publication inside the caller's transaction.
- When `@ShowPlan = 1`: returns one result set (`Ordinal`, `PartName`, `Definition`) without locking or mutating state.
- Retains all `z.SyncPublication`, `z.SyncConfig`, `z.SyncProgress`, and `z.SyncHistory` rows and never disables database- or table-level Change Tracking or CDC.
- Safe to repeat: drops `v_<Replacement>_z_Interface` views and shadow tables only for configs still in `Param5 = 'Prepared'`, so repeating cleanup on a `'Cancelled'` or `'Swapped'` campaign does not affect a newer campaign that reused the same explicit `@Replacement` name.

## Transactions, permissions, and limits

- **Transaction ownership**: Sets `NOCOUNT, XACT_ABORT ON`. Requires an active caller-initiated transaction (`@@trancount > 0`) when `@ShowPlan = 0`, uses an internal `SAVE TRANSACTION` (`z_usp_MoveTableCleanup`), and never opens, commits, or rolls back the outer transaction.
- **Concurrency**: Acquires transaction-scoped `z.Sync:<ConfigID>` semaphores (`@LockTimeout = -1`) in deterministic `ConfigID` order.
- **Permissions**: Requires `ALTER` / `DROP` on the temporary interface views, unswapped shadow tables, and retained backup tables, `EXECUTE` on `z.usp_AcquireSemaphore`, and `UPDATE` on `z.SyncConfig`, `z.SyncProgress`, and `z.SyncPublication`.

## Example

```sql
-- Drop retained backup tables after cutover and disable the publication
begin try
	begin tran;
	exec z.usp_MoveTableCleanup
		@PublicationName = N'RebuildOrders',
		@DropBackupTable = 1;
	commit;
end try
begin catch
	if @@trancount > 0 rollback;
	throw;
end catch;
```

## Dependencies

`z.SyncConfig`, `z.SyncConnection`, `z.SyncFilter`, `z.SyncProgress`, `z.SyncPublication`, `z.usp_AcquireSemaphore`.
