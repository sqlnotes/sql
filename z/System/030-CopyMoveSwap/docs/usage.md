# Using CopyMoveSwap (workflow patterns and examples)

[CopyMoveSwap](readme.md) · [Architecture and limitations](architecture.md) · [Framework reference](reference/readme.md)

CopyMoveSwap covers five operational scenarios—from standalone atomic swaps to multi-step online rebuilds, filegroup evacuation, indexed view relocation, and same-instance database copies. Each pattern below shows the end-to-end call sequence; see the [object reference](reference/readme.md) for complete parameter tables and limits.

## Pattern 1: Standalone atomic table swap (`z.usp_SwapTable` & `z.usp_SwapTables`)

Use `z.usp_SwapTable` when you have already created and populated a replacement table in the same schema and want to swap it into place atomically inside a caller-managed transaction while preserving constraints, indexes, foreign keys, DML triggers, and identity continuity.

### Single-table and cross-database swap

```sql
-- 1. Create and populate the replacement table (for example via z.usp_CopyTableSchema)
exec z.usp_CopyTableSchema
	@FullSourceTableName = N'dbo.Orders',
	@FullTargetTableName = N'dbo.Orders_tmp',
	@DataCompression = 'PAGE';
-- ... copy data into dbo.Orders_tmp ...

-- 2. Copy permissions and explicit ownership onto dbo.Orders_tmp before swapping
exec z.usp_CopyObjectPermission
	@SourceObject = N'dbo.Orders',
	@TargetObject = N'dbo.Orders_tmp',
	@ReplaceExisting = 1;

-- 3. Preview the swap plan (no transaction required)
declare @BackupName nvarchar(128);
exec z.usp_SwapTable
	@TableName = N'dbo.Orders',
	@Replacement = N'dbo.Orders_tmp',
	@BackupTableName = @BackupName output,
	@ShowPlan = 1;

-- 4. Execute atomic swap within a caller-managed transaction
begin try
	begin tran;
	exec z.usp_SwapTable
		@TableName = N'dbo.Orders',
		@Replacement = N'dbo.Orders_tmp',
		@BackupTableName = @BackupName output,
		@DropBackupTable = 0;
	commit;
end try
begin catch
	if @@trancount > 0 rollback;
	throw;
end catch;

select @BackupName BackupTableName;

-- 5. Swap tables in another database on the same SQL Server instance
begin try
	begin tran;
	exec z.usp_SwapTable
		@TableName = N'dbo.Orders',
		@Replacement = N'dbo.Orders_tmp',
		@BackupTableName = @BackupName output,
		@DropBackupTable = 1,
		@DatabaseName = N'AppDB';
	commit;
end try
begin catch
	if @@trancount > 0 rollback;
	throw;
end catch;
```

### Multi-table batch swap with caller-managed indexed view

Use `z.usp_SwapTables` when swapping related tables together (such as parent/child or circular foreign keys) so shared foreign keys are dropped and recreated once against the final swapped set. If `WITH SCHEMABINDING` indexed views reference any swapped table, drop and recreate them inside the same transaction:

```sql
-- 1. Preview the multi-table swap plan
declare @Tables nvarchar(max) = N'[
	{"TableName": "dbo.Customers", "Replacement": "dbo.Customers_tmp"},
	{"TableName": "dbo.Orders",    "Replacement": "dbo.Orders_tmp", "BackupTableName": "Orders_Old"}
]';
declare @BackupTables nvarchar(max);

exec z.usp_SwapTables
	@Tables = @Tables,
	@BackupTables = @BackupTables output,
	@ShowPlan = 1;

-- 2. Atomic cutover with an indexed view managed by the caller
begin try
	begin tran;
	drop view dbo.v_CustomerOrderTotals;

	exec z.usp_SwapTables
		@Tables = @Tables,
		@BackupTables = @BackupTables output,
		@DropBackupTable = 0;

	exec(N'create view dbo.v_CustomerOrderTotals with schemabinding as
		select c.CustomerID, count_big(*) OrderCount
		from dbo.Customers c
			inner join dbo.Orders o on o.CustomerID = c.CustomerID
		group by c.CustomerID;');
	create unique clustered index IX_v_CustomerOrderTotals on dbo.v_CustomerOrderTotals (CustomerID);
	commit;
end try
begin catch
	if @@trancount > 0 rollback;
	throw;
end catch;

select @BackupTables BackupTables;
```

**Notes**:
- Neither `z.usp_SwapTable` nor `z.usp_SwapTables` modifies table permissions or explicit ownership; call `z.usp_CopyObjectPermission (@ReplaceExisting = 1)` before swapping (including before recreating `EXECUTE AS SELF` or ownership-chained triggers).
- Both procedures require `@@trancount > 0` when `@ShowPlan = 0` and acquire a shared per-database transaction-scoped exclusive applock (`z.usp_SwapTable`).

## Pattern 2: Online table rebuild & move (`z.usp_MoveTable*`)

Use the four-step Change Tracking workflow when live writes must continue while a replacement table is created, populated with indexes in place, and kept caught up before a brief locked cutover.

**Prerequisite**: Enable database-level Change Tracking once on the target database (`ALTER DATABASE ... SET CHANGE_TRACKING = ON`).

```sql
-- Prerequisite: database-level Change Tracking must already be enabled on AppDB.
-- alter database AppDB set change_tracking = on (change_retention = 2 days, auto_cleanup = on);

declare @PubID int, @ConfigID int, @Replacement nvarchar(max), @BackupTables nvarchar(max);

-- 1. Prepare replacement table on FG_Swap with PAGE compression (outer transaction optional)
exec z.usp_MoveTablePrepare
	@PublicationName = N'RebuildOrders',
	@PublicationID = @PubID output,
	@TableName = N'dbo.Orders',
	@Replacement = @Replacement output,
	@FileGroupOrPartitionScheme = N'FG_Swap',
	@DataCompression = 'PAGE',
	@DatabaseName = N'AppDB',
	@ConfigID = @ConfigID output;

-- 2. Initial load + incremental catch-up ticks (must run with @@trancount = 0)
exec z.usp_MoveTableSync @PublicationID = @PubID, @RaiseError = 1;
exec z.usp_MoveTableSync @PublicationID = @PubID, @RaiseError = 1;

-- 3. Preview cutover readiness and statement plan (no locks, no mutations)
exec z.usp_MoveTableCutover
	@PublicationID = @PubID,
	@BackupTables = @BackupTables output,
	@ShowPlan = 1;

-- 4. Lossless cutover (caller transaction required when @ShowPlan = 0)
-- Optional: run `exec z.usp_RemoveBlocker;` right before `begin tran;` in the same batch
-- to terminate user sessions blocking TABLOCKX (requires SQL Agent).
begin try
	begin tran;
	exec z.usp_MoveTableCutover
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

select @BackupTables BackupTables;

-- 5. Later, drop retained backup table(s) and disable the swap publication
begin try
	begin tran;
	exec z.usp_MoveTableCleanup
		@PublicationID = @PubID,
		@DropBackupTable = 1;
	commit;
end try
begin catch
	if @@trancount > 0 rollback;
	throw;
end catch;
```

**Notes**:
- `z.usp_MoveTablePrepare` may be called outside a transaction (recommended for multi-table campaigns so `ALTER TABLE ... ENABLE CHANGE_TRACKING` `Sch-M` locks stay brief per table) or inside an outer transaction for all-or-nothing rollback.
- If concurrent sessions may block `TABLOCKX` during `z.usp_MoveTableCutover`, you may optionally call [`z.usp_RemoveBlocker`](../../docs/reference/z.usp_RemoveBlocker.md) immediately before `BEGIN TRAN` in the same batch (requires SQL Server Agent and terminates blocking user sessions, rolling back their open work).
- `z.usp_MoveTableCleanup` never disables Change Tracking; disable table-level Change Tracking manually afterward if no longer needed.

## Pattern 3: Online filegroup migration (`z.usp_MoveFileGroup*`)

Use the four-step filegroup wrapper to evacuate all supported single-filegroup non-partitioned and partitioned user tables from `@SourceFileGroup` to `@TargetFileGroup` under one `z.SyncPublication`, delegating preparation, sync, atomic `ALL`-table cutover, and cleanup to `z.usp_MoveTable*`.

**Prerequisite**: Enable database-level Change Tracking on the target database, and ensure both `@SourceFileGroup` and `@TargetFileGroup` are existing writable `ROWS` filegroups.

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

**Notes**:
- Run `z.usp_MoveFileGroupPrepare @ShowPlan = 1` again after cleanup to verify remaining objects on `@SourceFileGroup`.
- **Decommissioning a `DEFAULT` filegroup**: If `@ShowPlan = 1` reports the `SourceFileGroupIsDefault` warning, switch the database's `DEFAULT` filegroup to `@TargetFileGroup` (`ALTER DATABASE ... MODIFY FILEGROUP ... DEFAULT`) and handle system objects such as `dbo.MSchange_tracking_history` manually before removing `@SourceFileGroup`.
- Indexed views reported as `IndexedView` in `@ShowPlan = 1` can be moved individually with Pattern 4 (`z.usp_MoveIndexedView`).

## Pattern 4: Move or rebuild indexed views (`z.usp_MoveIndexedView`)

Use `z.usp_MoveIndexedView` to relocate an indexed view's unique clustered index and nonclustered indexes to another filegroup or partition scheme, or to change their data compression in place, without dropping the view or losing view permissions and extended properties.

```sql
-- 1. Preview statements targeting AppDB without modifying storage
exec z.usp_MoveIndexedView
	@ViewName = N'dbo.v_CustomerOrderTotals',
	@FileGroupOrPartitionScheme = N'FG_New',
	@DataCompression = 'PAGE',
	@DatabaseName = N'AppDB',
	@ShowPlan = 1;

-- 2. Execute the move online (Enterprise/Developer edition, outside an explicit transaction)
exec z.usp_MoveIndexedView
	@ViewName = N'dbo.v_CustomerOrderTotals',
	@FileGroupOrPartitionScheme = N'FG_New',
	@DataCompression = 'PAGE',
	@Online = 1,
	@DatabaseName = N'AppDB';

-- 3. Move onto a partition scheme (partition column must be part of the unique clustered key)
exec z.usp_MoveIndexedView
	@ViewName = N'dbo.v_CustomerOrderTotals',
	@FileGroupOrPartitionScheme = N'PS_OrderDate(OrderDate)',
	@DatabaseName = N'AppDB';

-- 4. Rebuild in place to change compression while keeping current storage placement
exec z.usp_MoveIndexedView
	@ViewName = N'dbo.v_CustomerOrderTotals',
	@DataCompression = 'ROW',
	@DatabaseName = N'AppDB';
```

**Notes**:
- `@Online = 1` requires SQL Server Enterprise or Developer edition and must run with `@@trancount = 0` and `IMPLICIT_TRANSACTIONS OFF`. Disabled nonclustered indexes are moved offline and immediately re-disabled.
- When moving onto `<PartitionSchemeName>(<ColumnName>)`, `<ColumnName>` must be part of the unique clustered index key and every unique nonclustered index key on the view.

## Pattern 5: Same-instance database copy (`z.usp_CopyDatabase*`)

Use the four-step database copy workflow to copy a source database into a pre-created target database on the same SQL Server instance using Change Tracking (`020-Sync`) for data transfer and idempotent metadata deployment during `Finalize`.

**Prerequisites**:
1. Create the target database on the same SQL Server instance with any non-default writable `ROWS` filegroups required by objects being copied.
2. Enable database-level Change Tracking on the source database (`ALTER DATABASE ... SET CHANGE_TRACKING = ON`).
3. **Stop all writes on `@SourceDatabaseName` before running `z.usp_CopyDatabaseFinalize`** (`Finalize` does not acquire source table locks).

```sql
-- Prerequisite: create AppDB_Copy (with required non-default filegroups) and enable DB Change Tracking on AppDB.
-- alter database AppDB set change_tracking = on (change_retention = 2 days, auto_cleanup = on);

declare @PubID int, @PlanJson nvarchar(max);

-- 1. Preview preparation plan (read-only)
exec z.usp_CopyDatabasePrepare
	@SourceDatabaseName = N'AppDB',
	@TargetDatabaseName = N'AppDB_Copy',
	@ShowPlan = 1;

-- 2. Prepare target schemas, prerequisites, tables, and Sync configs
exec z.usp_CopyDatabasePrepare
	@SourceDatabaseName = N'AppDB',
	@TargetDatabaseName = N'AppDB_Copy',
	@PublicationName = N'Copy_AppDB_To_AppDB_Copy',
	@PublicationID = @PubID output;

-- 3. Initial load and incremental catch-up ticks (@@trancount = 0)
exec z.usp_CopyDatabaseSync @PublicationID = @PubID, @RaiseError = 1;
exec z.usp_CopyDatabaseSync @PublicationID = @PubID, @RaiseError = 1;

-- 4. Stop writes on AppDB, then preview and run Finalize (@@trancount = 0)
exec z.usp_CopyDatabaseFinalize @PublicationID = @PubID, @ShowPlan = 1;
exec z.usp_CopyDatabaseFinalize @PublicationID = @PubID, @WithCheck = 1, @ContinueOnError = 1;

-- Optional: abort an unfinished campaign before Finalize (drops only campaign-owned interface views)
-- exec z.usp_CopyDatabaseCleanup @PublicationID = @PubID;
```

**Notes**:
- `z.usp_CopyDatabasePrepare` is safely re-runnable: it skips already-existing target tables and already-prepared active configs without resetting `z.SyncProgress`, and re-running against a `Finalized` or `Cancelled` publication reactivates it for a fresh sync pass.
- `z.usp_CopyDatabaseFinalize` is safely re-runnable: once Phase A finishes, re-running skips Phase A and re-runs idempotent Phase B. Because `z.usp_CopySequence (@SyncCurrentValue = 1)` resets sequences to the source's exact value, do not re-run `Finalize` after the target database starts taking live writes.
