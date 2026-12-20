# z.usp_MoveFileGroupPrepare

[CopyMoveSwap](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_MoveFileGroupPrepare.sql)

## Purpose and behavior

Discovers non-system objects on `@SourceFileGroup` and prepares a `MoveFileGroup` campaign under a single `z.SyncPublication`, cloning single-filegroup partition schemes onto `@TargetFileGroup` and preparing every supported table via [z.usp_MoveTablePrepare](z.usp_MoveTablePrepare.md) in descending `RowCount` order (`RowCount desc, SchemaName, ObjectName`) so the largest tables sync first.

Execution flow:

1. Validates `@SourceFileGroup` and `@TargetFileGroup` (both must be distinct existing writable `ROWS` filegroups), `@DataCompression`, `@SourceTransactionIsolationLevel` (rejecting `'read uncommitted'`), `@BatchSize`, `@InitDeltaIntervalInSecond`, `@PublicationName`, `@DatabaseName`, and the presence of the `ChangeTracking` `z.SyncFilter`.
2. Discovers all non-system objects on `@SourceFileGroup` and classifies each as eligible or unsupported (see [Architecture and limitations](../architecture.md#supported-objects-filegroup-mapping-exclusions-and-limits)):
   - Eligible non-partitioned user tables (`is_ms_shipped = 0`, non-timestamp PK, 100% of base table, indexes, and non-zero `lob_data_space_id` on `@SourceFileGroup`).
   - Eligible partitioned user tables (`is_ms_shipped = 0`, non-timestamp PK, all indexes aligned on a single partition scheme whose active partitions and `NEXT USED` slots reside 100% on `@SourceFileGroup`).
   - Unsupported objects (mixed-filegroup tables, multi-filegroup schemes, unaligned partitioned tables, `NoPrimaryKey`, `IndexedView`, `SchemaBoundDependency`, `EmptyPartitionScheme`, `ActiveMoveExists`, `SchemaZHostTable`, or features rejected by `z.usp_CopyTableSchema`/`z.usp_SwapTable`) are skipped without blocking. System objects are never supported, moved, or recorded.
3. When `@ShowPlan = 1`, returns the discovery result set without modifying any objects or metadata.
4. When `@ShowPlan = 0`, resolves or creates the `MoveFileGroup` `z.SyncPublication` via [z.usp_MoveEnsurePublication](z.usp_MoveEnsurePublication.md), clones each eligible single-filegroup partition scheme on its existing partition function onto `@TargetFileGroup` (preserving per-partition compression when `@DataCompression` is `null`; scheme names are not swapped back), persists the `MoveFileGroup` JSON metadata (`Kind`, `SourceFileGroup`, `TargetFileGroup`, `PartitionSchemes`, and optional `UnsupportedObjects`) in `z.SyncPublication.Description`, and prepares each eligible table via `z.usp_MoveTablePrepare`.

## Parameters and defaults

```text
@SourceFileGroup nvarchar(128)
@TargetFileGroup nvarchar(128)
@PublicationName nvarchar(128) = null
@PublicationID int = null output
@DataCompression varchar(20) = null
@BatchSize int = 1500
@InitDeltaIntervalInSecond int = 0
@SourceTransactionIsolationLevel varchar(32) = 'read committed'
@RecordUnsupported bit = 0
@DatabaseName nvarchar(max) = null
@ShowPlan bit = 0
```

- `@SourceFileGroup`: Required. Existing writable `ROWS` filegroup to evacuate.
- `@TargetFileGroup`: Required. Existing writable `ROWS` filegroup (distinct from `@SourceFileGroup`) receiving the moved tables.
- `@PublicationName`: Optional `z.SyncPublication.Name` for the campaign (auto-generated when both `@PublicationName` and `@PublicationID` are `null`).
- `@PublicationID`: Optional `OUTPUT`. Existing or newly created `z.SyncPublication.PublicationID`.
- `@DataCompression`: Optional compression override (`NONE`, `ROW`, `PAGE`, `COLUMNSTORE`, `COLUMNSTORE_ARCHIVE`) passed to `z.usp_MoveTablePrepare`. When `null`, preserves existing compression (including per-partition compression on partitioned tables).
- `@BatchSize`: Passed to `z.usp_MoveTablePrepare` (`1500` default).
- `@InitDeltaIntervalInSecond`: Passed to `z.usp_MoveTablePrepare` (`0` default).
- `@SourceTransactionIsolationLevel`: Passed to `z.usp_MoveTablePrepare` (`'read committed'` default; `'read uncommitted'` is rejected).
- `@RecordUnsupported`: When `1`, writes non-system unsupported objects to `UnsupportedObjects` inside `z.SyncPublication.Description` JSON (`0` default). System objects are never written.
- `@DatabaseName`: Target database on the same SQL Server instance (`null` defaults to current database).
- `@ShowPlan`: When `1`, runs read-only without requiring a transaction and returns discovered non-system objects (`ObjectClass`, `SchemaName`, `ObjectName`, `PartitionSchemeName`, `Action`, `TargetPlacement`, `RowCount`, `Reason`, `Warning`).

## Results and side effects

- When `@ShowPlan = 1`: returns one result set (`ObjectClass`, `SchemaName`, `ObjectName`, `PartitionSchemeName`, `Action`, `TargetPlacement`, `RowCount`, `Reason`, `Warning`). Informational `Warning` flags include:
  - `DBChangeTrackingDisabled`
  - `PreExistingTableChangeTracking`
  - `SourceFileGroupIsDefault` (switch `DEFAULT` to `@TargetFileGroup` and handle system tables like `dbo.MSchange_tracking_history` manually before removing `@SourceFileGroup`)
  - `DatabaseDdlTriggerEnabled` (enabled database-level DDL triggers fire on every DDL statement during prepare, cutover, and cleanup and can significantly slow large campaigns unless temporarily disabled)
- When `@ShowPlan = 0`: returns no result set, populates `@PublicationID`, creates cloned partition schemes, persists `z.SyncPublication.Description` JSON, and prepares all eligible tables via `z.usp_MoveTablePrepare`.

## Transactions, permissions, and limits

- **Transaction ownership and resumability**: Sets `NOCOUNT, XACT_ABORT ON`. Has no internal transaction control and does not require a caller transaction. Running outside a transaction is recommended so `ALTER TABLE ... ENABLE CHANGE_TRACKING` `Sch-M` locks stay brief per table and an interrupted run can be resumed cleanly by re-running `z.usp_MoveFileGroupPrepare` with the same `@PublicationID` or `@PublicationName` (campaign metadata and cloned partition schemes are persisted before the per-table loop). If an error occurs outside a transaction, already-created objects remain in place and can be resumed or cleaned up with [z.usp_MoveFileGroupCleanup](z.usp_MoveFileGroupCleanup.md).
- **Change Tracking prerequisite**: Database-level Change Tracking must be enabled on `@DatabaseName` when `@ShowPlan = 0`.
- **Permissions**: Requires `CREATE PARTITION SCHEME` (when partitioned tables exist) plus all permissions required by [z.usp_MoveTablePrepare](z.usp_MoveTablePrepare.md) and `VIEW DEFINITION` on filegroups, partition schemes, and tables.

## Example

```sql
declare @PubID int;

-- Preview eligible and unsupported non-system objects on FG_Old
exec z.usp_MoveFileGroupPrepare
	@SourceFileGroup = N'FG_Old',
	@TargetFileGroup = N'FG_New',
	@DatabaseName = N'AppDB',
	@ShowPlan = 1;

-- Prepare campaign
exec z.usp_MoveFileGroupPrepare
	@SourceFileGroup = N'FG_Old',
	@TargetFileGroup = N'FG_New',
	@PublicationName = N'MoveAppDB_OldToNew',
	@PublicationID = @PubID output,
	@RecordUnsupported = 1,
	@DatabaseName = N'AppDB';
```

## Dependencies

`z.fn_ResolveDatabaseName`, `z.SyncConfig`, `z.SyncConnection`, `z.SyncFilter`, `z.SyncProgress`, `z.SyncPublication`, `z.usp_MoveEnsurePublication`, `z.usp_MoveTablePrepare`.
