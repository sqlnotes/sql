# z.usp_MoveFileGroupCleanup

[CopyMoveSwap](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_MoveFileGroupCleanup.sql)

## Purpose and behavior

Cleans up a `MoveFileGroup` campaign inside a caller-initiated transaction by validating the publication via [z.usp_MoveFileGroupResolvePublication](z.usp_MoveFileGroupResolvePublication.md), delegating table/metadata cleanup to [z.usp_MoveTableCleanup](z.usp_MoveTableCleanup.md), and dropping unused cloned partition schemes (`NewScheme` on cancel, or `OldScheme` on post-swap `@DropBackupTable = 1` when no referencing indexes remain).

## Parameters and defaults

```text
@PublicationID int = null
@PublicationName nvarchar(128) = null
@DropBackupTable bit = 0
@ShowPlan bit = 0
```

- `@PublicationID`: Target `MoveFileGroup` publication ID.
- `@PublicationName`: Target `MoveFileGroup` publication name.
- `@DropBackupTable`: Passed to `z.usp_MoveTableCleanup` (`0` default). When `1` after cutover, drops retained backup tables and any now-unused source partition schemes.
- `@ShowPlan`: When `1`, previews the combined cleanup and partition-scheme drop plan (`Ordinal`, `PartName`, `Definition`) without locking or mutating state (`0` default).

## Results and side effects

- When `@ShowPlan = 0`: returns no result set, drops eligible temporary/backup tables and unused cloned/source partition schemes, and disables configs and the publication inside the caller's transaction.
- When `@ShowPlan = 1`: returns one result set (`Ordinal`, `PartName`, `Definition`) without locking or modifying objects.
- Never deletes `020-Sync` metadata history and never disables database- or table-level Change Tracking.

## Transactions, permissions, and limits

- **Transaction ownership**: Sets `NOCOUNT, XACT_ABORT ON`. Requires an active caller-initiated transaction (`@@trancount > 0`) when `@ShowPlan = 0`, uses an internal `SAVE TRANSACTION` (`z_usp_MoveFileGroupCleanup`), and never opens, commits, or rolls back the outer transaction.
- **Post-cleanup verification**: Run `z.usp_MoveFileGroupPrepare @ShowPlan = 1` afterward to verify remaining objects on `@SourceFileGroup`. If `@SourceFileGroup` is the database's `DEFAULT` filegroup, switch `DEFAULT` to `@TargetFileGroup` and handle system objects such as `dbo.MSchange_tracking_history` manually before removing `@SourceFileGroup`.
- **Permissions**: Requires `DROP PARTITION SCHEME` (or `ALTER ANY DATASPACE` / `CONTROL` / `db_owner`) plus all permissions required by [z.usp_MoveTableCleanup](z.usp_MoveTableCleanup.md).

## Example

```sql
begin try
	begin tran;
	exec z.usp_MoveFileGroupCleanup
		@PublicationName = N'MoveAppDB_OldToNew',
		@DropBackupTable = 1;
	commit;
end try
begin catch
	if @@trancount > 0 rollback;
	throw;
end catch;
```

## Dependencies

`z.SyncConfig`, `z.SyncProgress`, `z.usp_MoveFileGroupResolvePublication`, `z.usp_MoveTableCleanup`.
