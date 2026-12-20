# z.usp_MoveFileGroupCutover

[CopyMoveSwap](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_MoveFileGroupCutover.sql)

## Purpose and behavior

Performs atomic `ALL`-table lossless cutover for a `MoveFileGroup` campaign inside a caller-initiated transaction by validating the publication via [z.usp_MoveFileGroupResolvePublication](z.usp_MoveFileGroupResolvePublication.md), delegating the table cutover to [z.usp_MoveTableCutover](z.usp_MoveTableCutover.md), and when `@DropBackupTable = 1`, dropping any cloned source partition schemes (`OldScheme` in `z.SyncPublication.Description`) that no longer have referencing indexes.

## Parameters and defaults

```text
@PublicationID int = null
@PublicationName nvarchar(128) = null
@BackupTables nvarchar(max) = null output
@DropBackupTable bit = 0
@WithCheck bit = 1
@FinalSyncIterations int = 3
@ShowPlan bit = 0
```

- `@PublicationID`: Target `MoveFileGroup` publication ID.
- `@PublicationName`: Target `MoveFileGroup` publication name.
- `@BackupTables`: Optional `OUTPUT`. JSON array of swapped tables and resolved backup table names returned by `z.usp_MoveTableCutover`.
- `@DropBackupTable`: Passed to `z.usp_MoveTableCutover` (`0` default). When `1`, also drops unused source partition schemes in the same transaction.
- `@WithCheck`: Passed to `z.usp_MoveTableCutover` (`1` default).
- `@FinalSyncIterations`: Passed to `z.usp_MoveTableCutover` (`3` default).
- `@ShowPlan`: When `1`, previews the combined cutover and partition-scheme drop plan (`Ordinal`, `PartName`, `Definition`) and populates `@BackupTables` without locking or mutating state (`0` default).

## Results and side effects

- When `@ShowPlan = 0`: returns no result set, populates `@BackupTables`, performs atomic `ALL`-table cutover, and drops now-unused source partition schemes when `@DropBackupTable = 1`.
- When `@ShowPlan = 1`: returns one result set (`Ordinal`, `PartName`, `Definition`) and populates `@BackupTables` without acquiring locks or modifying objects.
- Throws error `50000` if called outside a transaction or under `READ UNCOMMITTED` / `SNAPSHOT` isolation (`@ShowPlan = 0`), if the publication is not a valid `MoveFileGroup` publication, or if `z.usp_MoveTableCutover` rejects readiness or locking.

## Transactions, permissions, and limits

- **Transaction ownership**: Sets `NOCOUNT, XACT_ABORT ON`. Requires an active caller-initiated transaction (`@@trancount > 0`) when `@ShowPlan = 0`, uses an internal `SAVE TRANSACTION` (`z_usp_MoveFileGroupCutover`), and never opens, commits, or rolls back the outer transaction.
- **Isolation level**: Requires `READ COMMITTED`, `REPEATABLE READ`, or `SERIALIZABLE` when `@ShowPlan = 0`.
- **Blocking**: Same locking and optional [`z.usp_RemoveBlocker`](../../../docs/reference/z.usp_RemoveBlocker.md) guidance as [z.usp_MoveTableCutover](z.usp_MoveTableCutover.md).
- **Permissions**: Requires `DROP PARTITION SCHEME` (or `ALTER ANY DATASPACE` / `CONTROL` / `db_owner` when `@DropBackupTable = 1` drops unused schemes) plus all permissions required by [z.usp_MoveTableCutover](z.usp_MoveTableCutover.md).

## Example

```sql
declare @BackupTables nvarchar(max);

begin try
	begin tran;
	exec z.usp_MoveFileGroupCutover
		@PublicationName = N'MoveAppDB_OldToNew',
		@BackupTables = @BackupTables output,
		@DropBackupTable = 0,
		@WithCheck = 1;
	commit;
end try
begin catch
	if @@trancount > 0 rollback;
	throw;
end catch;
```

## Dependencies

`z.SyncConfig`, `z.usp_MoveFileGroupResolvePublication`, `z.usp_MoveTableCutover`.
