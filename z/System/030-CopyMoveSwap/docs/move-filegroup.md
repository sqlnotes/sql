# Online Filegroup Migration (`z.usp_MoveFileGroup*`)

[CopyMoveSwap](readme.md) | [System documentation](../../docs/readme.md)

## Online Filegroup Migration Workflow (`z.usp_MoveFileGroup*`)

Use the four-step filegroup wrapper to move all supported single-filegroup non-partitioned and partitioned user tables from `@SourceFileGroup` to `@TargetFileGroup` under a single `z.SyncPublication`, delegating table preparation, publication sync (`z.usp_SyncPublication`), atomic `ALL`-table cutover, and cleanup to `z.usp_MoveTable*`:

1. Enable database-level Change Tracking once on the target database (`ALTER DATABASE ... SET CHANGE_TRACKING = ON`).
2. Preview with [`z.usp_MoveFileGroupPrepare`](#zusp_movefilegroupprepare) (`@ShowPlan = 1`) to inspect every non-system object on `@SourceFileGroup` (eligible tables, single-filegroup partitioned tables, unsupported objects, and warnings). Then run `z.usp_MoveFileGroupPrepare` (typically outside a transaction so enabling table-level Change Tracking only holds brief per-table `Sch-M` locks and an interrupted run can be resumed cleanly; callers may still wrap it in an outer transaction when all-or-nothing rollback is desired). Unsupported objects are skipped without blocking and can optionally be recorded in `z.SyncPublication.Description` via `@RecordUnsupported = 1` (system objects are never supported and never written to `Description`). Tables are registered in descending `RowCount` order (`RowCount desc, SchemaName, ObjectName`) so the largest tables sync first.
3. Call [`z.usp_MoveFileGroupSync`](#zusp_movefilegroupsync) outside any transaction (once for initial load and repeatedly as needed) to synchronize all prepared tables via `z.usp_SyncPublication`.
4. Preview with [`z.usp_MoveFileGroupCutover`](#zusp_movefilegroupcutover) (`@ShowPlan = 1`) and execute the atomic `ALL`-table cutover inside a caller transaction. If concurrent sessions may block `TABLOCKX`, callers may optionally run [`z.usp_RemoveBlocker`](../../docs/reference/remove-blocker.md) right before `BEGIN TRAN` in the same batch.
5. Call [`z.usp_MoveFileGroupCleanup`](#zusp_movefilegroupcleanup) inside a caller transaction to cancel an unswapped campaign (dropping shadow tables, `v_<Replacement>_z_Interface` views, and cloned target partition schemes) or drop retained post-cutover backup tables and now-unused source partition schemes (`@DropBackupTable = 1`). Run `z.usp_MoveFileGroupPrepare @ShowPlan = 1` afterward to verify remaining objects on `@SourceFileGroup`. Note that `Cleanup` never disables Change Tracking (disable table-level Change Tracking manually afterward if no longer needed), and if `@SourceFileGroup` is the database's `DEFAULT` filegroup (`SourceFileGroupIsDefault`), switch the default filegroup to `@TargetFileGroup` and handle system objects such as `dbo.MSchange_tracking_history` manually before removing `@SourceFileGroup`.

### Filegroup Migration Quick Start

```sql
declare @PubID int, @BackupTables nvarchar(max);

-- 1. Inspect eligible and unsupported non-system objects on FG_Old
exec z.usp_MoveFileGroupPrepare
	@SourceFileGroup = N'FG_Old',
	@TargetFileGroup = N'FG_New',
	@DatabaseName = N'AppDB',
	@ShowPlan = 1;

-- 2. Prepare campaign (no outer transaction required; unsupported objects are skipped)
exec z.usp_MoveFileGroupPrepare
	@SourceFileGroup = N'FG_Old',
	@TargetFileGroup = N'FG_New',
	@PublicationName = N'MoveAppDB_OldToNew',
	@PublicationID = @PubID output,
	@RecordUnsupported = 1,
	@DatabaseName = N'AppDB';

-- 3. Initial load + incremental catch-up ticks (@@trancount = 0, IMPLICIT_TRANSACTIONS OFF)
exec z.usp_MoveFileGroupSync @PublicationID = @PubID, @RaiseError = 1;
exec z.usp_MoveFileGroupSync @PublicationID = @PubID, @RaiseError = 1;

-- 4. Atomic ALL-table cutover (caller transaction required when @ShowPlan = 0)
-- Optional: run `exec z.usp_RemoveBlocker;` right before `begin tran;` in the same batch
-- to terminate user sessions blocking TABLOCKX (requires SQL Agent).
begin try
	begin tran;
	exec z.usp_MoveFileGroupCutover
		@PublicationID = @PubID,
		@BackupTables = @BackupTables output,
		@DropBackupTable = 0,
		@WithCheck = 1;
	commit;
end try
begin catch
	if @@trancount > 0 rollback;
	throw;
end catch;

-- 5. Later, drop retained backup tables and unused source partition schemes
begin try
	begin tran;
	exec z.usp_MoveFileGroupCleanup
		@PublicationID = @PubID,
		@DropBackupTable = 1;
	commit;
end try
begin catch
	if @@trancount > 0 rollback;
	throw;
end catch;
```

### Supported & Unsupported Filegroup Objects

- **Supported**:
  - Non-partitioned user tables (`is_ms_shipped = 0`) with a non-timestamp primary key, compatible with `z.usp_CopyTableSchema` and `z.usp_MoveTablePrepare`, whose base table, all indexes, and non-zero `lob_data_space_id` reside 100% on `@SourceFileGroup`.
  - Partitioned user tables (`is_ms_shipped = 0`) with a non-timestamp primary key whose indexes are all aligned on a single partition scheme whose destination filegroups (all active partitions and any `NEXT USED` slots) reside 100% on `@SourceFileGroup`. Each such scheme is cloned on its existing partition function onto `@TargetFileGroup` (preserving per-partition compression when `@DataCompression` is `null`); partition scheme names are not swapped back to the old scheme names.
- **Not supported (skipped without blocking, reported in `@ShowPlan = 1`, optionally recorded in `z.SyncPublication.Description` via `@RecordUnsupported = 1`)**:
  - Mixed-filegroup non-partitioned tables (any index or non-zero `lob_data_space_id` on another filegroup, including standalone nonclustered indexes or stranded LOBs on `@SourceFileGroup`).
  - Multi-filegroup partition schemes and partitioned tables whose partition scheme maps any partition or `NEXT USED` slot to another filegroup, or partitioned tables with unaligned indexes.
  - Tables without a primary key (`NoPrimaryKey`).
  - Indexed views (`IndexedView`, which can be moved individually using [`z.usp_MoveIndexedView`](move-indexed-view.md)) and tables referenced by `WITH SCHEMABINDING` views, indexed views, or functions (`SchemaBoundDependency`).
  - Empty partition schemes (`EmptyPartitionScheme`), tables with features rejected by `z.usp_CopyTableSchema` or `z.usp_SwapTable`, tables with an active prepared move in another publication (`ActiveMoveExists`), and Schema Z's own `z.*` tables when targeting the host database (`SchemaZHostTable`).
- **System objects**: `is_ms_shipped = 1`, internal tables, Service Broker queues, and system schemas (`sys`, `INFORMATION_SCHEMA`) are never supported, never moved, and never written to `z.SyncPublication.Description`.

## `z.usp_MoveFileGroupPrepare`

Source: [z.usp_MoveFileGroupPrepare.sql](../modules/1070%20Procedures/z.usp_MoveFileGroupPrepare.sql)

Inspects `@SourceFileGroup` and prepares a `MoveFileGroup` `z.SyncPublication` containing cloned single-filegroup partition schemes and `z.usp_MoveTablePrepare` configs for every supported table.

### Parameters

| Parameter | Type | Default | Description |
| --- | --- | --- | --- |
| `@SourceFileGroup` | `nvarchar(128)` | *(required)* | Existing writable `ROWS` filegroup to evacuate. |
| `@TargetFileGroup` | `nvarchar(128)` | *(required)* | Existing writable `ROWS` filegroup (distinct from `@SourceFileGroup`) receiving the moved tables. |
| `@PublicationName` | `nvarchar(128)` | `null` | Optional `z.SyncPublication.Name` for the campaign (auto-generated when both `@PublicationName` and `@PublicationID` are `null`). |
| `@PublicationID` | `int` `output` | `null` | Existing or newly created `z.SyncPublication.PublicationID`. |
| `@DataCompression` | `varchar(20)` | `null` | Optional compression override (`NONE`, `ROW`, `PAGE`, `COLUMNSTORE`, `COLUMNSTORE_ARCHIVE`) passed to `z.usp_MoveTablePrepare`. When `null`, preserves existing compression (including per-partition compression on partitioned tables). |
| `@BatchSize` | `int` | `1500` | Passed to `z.usp_MoveTablePrepare`. |
| `@InitDeltaIntervalInSecond` | `int` | `0` | Passed to `z.usp_MoveTablePrepare`. |
| `@SourceTransactionIsolationLevel` | `varchar(32)` | `'read committed'` | Passed to `z.usp_MoveTablePrepare` (`'read uncommitted'` is rejected). |
| `@RecordUnsupported` | `bit` | `0` | When `1`, writes non-system unsupported objects to `UnsupportedObjects` inside `z.SyncPublication.Description` JSON. System objects are never written. |
| `@DatabaseName` | `nvarchar(max)` | `null` | Target database on the same SQL Server instance (`null` defaults to current database). |
| `@ShowPlan` | `bit` | `0` | When `1`, runs read-only without requiring a transaction and returns discovered non-system objects (`ObjectClass`, `SchemaName`, `ObjectName`, `PartitionSchemeName`, `Action`, `TargetPlacement`, `RowCount`, `Reason`, `Warning`). Informational `Warning` flags include `DBChangeTrackingDisabled`, `PreExistingTableChangeTracking`, `SourceFileGroupIsDefault` (switch `DEFAULT` to `@TargetFileGroup` and handle system tables like `dbo.MSchange_tracking_history` manually if decommissioning `@SourceFileGroup`), and `DatabaseDdlTriggerEnabled` (enabled database-level DDL triggers fire on every DDL statement during prepare, cutover, and cleanup and can significantly slow large campaigns unless temporarily disabled). |

Tables are prepared and registered in descending `RowCount` order (`RowCount desc, SchemaName, ObjectName`) so the largest tables sync first. `z.usp_MoveFileGroupPrepare` has no internal transaction control and does not require a caller transaction: running without an outer transaction keeps `ALTER TABLE ... ENABLE CHANGE_TRACKING` `Sch-M` locks brief per table and allows resuming a partially completed run by re-running `z.usp_MoveFileGroupPrepare` with the same `@PublicationID` or `@PublicationName` (campaign metadata and cloned partition schemes are persisted before the per-table loop). If an error occurs while running outside a transaction, already-created objects (such as cloned schemes, publication metadata, or earlier shadow tables) remain in place and can be resumed or cleaned up with `z.usp_MoveFileGroupCleanup`.

## `z.usp_MoveFileGroupSync`

Source: [z.usp_MoveFileGroupSync.sql](../modules/1070%20Procedures/z.usp_MoveFileGroupSync.sql)

Validates a `MoveFileGroup` publication and runs publication synchronization via `z.usp_MoveTableSync` → [`z.usp_SyncPublication`](../../020-Sync/docs/reference/z.usp_SyncPublication.md) outside any caller transaction (`@@trancount = 0`, `IMPLICIT_TRANSACTIONS OFF`). Concurrency is governed by `z.SyncPublication.MaxInitializationTasks` and `MaxIncrementalTasks` (default `3` each, using `010-Jobs` WorkerPool when total effective workers across both groups exceed `1`, or inline when `1`).

| Parameter | Type | Default | Description |
| --- | --- | --- | --- |
| `@PublicationID` | `int` | `null` | Target `MoveFileGroup` publication ID. |
| `@PublicationName` | `nvarchar(128)` | `null` | Target `MoveFileGroup` publication name. |
| `@RaiseError` | `bit` | `0` | Passed to `z.usp_MoveTableSync`. |

## `z.usp_MoveFileGroupCutover`

Source: [z.usp_MoveFileGroupCutover.sql](../modules/1070%20Procedures/z.usp_MoveFileGroupCutover.sql)

Performs atomic `ALL`-table lossless cutover for a `MoveFileGroup` publication inside a caller-initiated transaction via `z.usp_MoveTableCutover`, and when `@DropBackupTable = 1`, drops cloned source partition schemes that no longer have referencing indexes.

| Parameter | Type | Default | Description |
| --- | --- | --- | --- |
| `@PublicationID` | `int` | `null` | Target `MoveFileGroup` publication ID. |
| `@PublicationName` | `nvarchar(128)` | `null` | Target `MoveFileGroup` publication name. |
| `@BackupTables` | `nvarchar(max)` `output` | `null` | JSON array of swapped tables and resolved backup table names returned by `z.usp_MoveTableCutover`. |
| `@DropBackupTable` | `bit` | `0` | Passed to `z.usp_MoveTableCutover`. When `1`, also drops unused source partition schemes in the same transaction. |
| `@WithCheck` | `bit` | `1` | Passed to `z.usp_MoveTableCutover`. |
| `@FinalSyncIterations` | `int` | `3` | Passed to `z.usp_MoveTableCutover`. |
| `@ShowPlan` | `bit` | `0` | When `1`, previews the combined cutover and partition-scheme drop plan without locking or mutating state. |

## `z.usp_MoveFileGroupCleanup`

Source: [z.usp_MoveFileGroupCleanup.sql](../modules/1070%20Procedures/z.usp_MoveFileGroupCleanup.sql)

Cleans up a `MoveFileGroup` publication inside a caller-initiated transaction via `z.usp_MoveTableCleanup`, dropping unused cloned target partition schemes on cancel or unused source partition schemes on post-swap `@DropBackupTable = 1`.

| Parameter | Type | Default | Description |
| --- | --- | --- | --- |
| `@PublicationID` | `int` | `null` | Target `MoveFileGroup` publication ID. |
| `@PublicationName` | `nvarchar(128)` | `null` | Target `MoveFileGroup` publication name. |
| `@DropBackupTable` | `bit` | `0` | Passed to `z.usp_MoveTableCleanup`. When `1` after cutover, drops retained backup tables and any now-unused source partition schemes. |
| `@ShowPlan` | `bit` | `0` | When `1`, previews the combined cleanup and partition-scheme drop plan without locking or mutating state. |


## Internal Helper

- `z.usp_MoveFileGroupResolvePublication` ([source](../modules/1070%20Procedures/z.usp_MoveFileGroupResolvePublication.sql)): validates and resolves a `MoveFileGroup` `z.SyncPublication`.
