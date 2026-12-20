# z.usp_CopyDatabasePrepare

[CopyMoveSwap](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_CopyDatabasePrepare.sql)

## Purpose and behavior

Prepares a same-instance database copy campaign under a single `z.SyncPublication`, deploying prerequisite metadata and missing tables to a pre-created target database, enabling table-level Change Tracking on source tables, deploying temporary `v_<Table>_z_Interface` views/triggers in the target database, and registering `020-Sync` `ChangeTracking` configs in descending `RowCount` order.

Execution flow:

1. Validates `@SourceDatabaseName` and `@TargetDatabaseName` (distinct online accessible databases on the local instance), `@ShowPlan` (`0`, `1`, or `2`), `@DataCompression`, `@SourceTransactionIsolationLevel` (rejecting `'read uncommitted'`), `@BatchSize`, `@InitDeltaIntervalInSecond`, `@PublicationName`, the `ChangeTracking` `z.SyncFilter`, and database-level Change Tracking on `@SourceDatabaseName` (required when `@ShowPlan = 0`).
2. Validates required non-default `ROWS` filegroups in `@TargetDatabaseName` (using target database collation; source `DEFAULT` filegroup maps to target `DEFAULT` regardless of name) and checks upfront that no existing source or target objects collide with planned `v_<Table>_z_Interface` / `TRI_v_<Table>_z_Interface` names before creating any object.
3. Registers or reuses `z.SyncConnection` rows and the `CopyDatabase` `z.SyncPublication` (persisting `Kind`, `SourceDatabase`, `TargetDatabase`, `ExcludeSchemaZ`, and `UnsupportedTables` in `z.SyncPublication.Description` JSON).
4. Deploys missing schemas, XML schema collections, alias types, all non-SchemaZ partition functions and `ROWS` partition schemes, computed-column scalar UDFs, and missing tables with all indexes, XML indexes, and per-partition compression (deferring `DEFAULT` constraints and sequences to [z.usp_CopyDatabaseFinalize](z.usp_CopyDatabaseFinalize.md), and preserving any pre-existing target tables untouched).
5. Enables table-level Change Tracking on source tables, deploys temporary `v_<Table>_z_Interface` views/triggers in target, and registers `020-Sync` `ChangeTracking` configs (`Param1` = `Param2` = quoted `[schema].[table]`, `TargetObject` = quoted interface view, `z.SyncProgress.Param5 = N'Prepared'`) in descending `RowCount` order.
6. Safely re-runnable: skips already-existing target tables and already-prepared active configs without resetting `z.SyncProgress`. Re-running `Prepare` against a `Finalized` or `Cancelled` publication reactivates it and prepares a fresh sync pass.

## Parameters and defaults

```text
@SourceDatabaseName nvarchar(max)
@TargetDatabaseName nvarchar(max)
@PublicationName nvarchar(128) = null
@PublicationID int = null output
@DataCompression varchar(20) = null
@BatchSize int = 1500
@InitDeltaIntervalInSecond int = 0
@SourceTransactionIsolationLevel varchar(32) = 'read committed'
@ExcludeSchemaZ bit = null
@ShowPlan tinyint = 0
@PlanJson nvarchar(max) = null output
```

- `@SourceDatabaseName`: Required. Source database on the local instance (database-level Change Tracking required when `@ShowPlan = 0`).
- `@TargetDatabaseName`: Required. Pre-created distinct target database on the local instance.
- `@PublicationName`: Optional `z.SyncPublication.Name` (auto-generated when both `@PublicationName` and `@PublicationID` are `null`).
- `@PublicationID`: Optional `OUTPUT`. Existing or newly created `z.SyncPublication.PublicationID`.
- `@DataCompression`: Optional compression override (`NONE`, `ROW`, `PAGE`, `COLUMNSTORE`, `COLUMNSTORE_ARCHIVE`). `null` (default) preserves source per-partition compression.
- `@BatchSize`: Sync batch size (`1500` default; `0` = unpaginated).
- `@InitDeltaIntervalInSecond`: Optional interleaved delta interval during initial load (`0` default).
- `@SourceTransactionIsolationLevel`: Isolation level for `z.usp_CopyDatabaseSync` (`'read committed'` default; `'read uncommitted'` is rejected).
- `@ExcludeSchemaZ`: `null` (default) auto-skips schema `z` when Schema Z is installed in source; `1` forces skip; `0` includes `z`.
- `@ShowPlan`: `0` (default) = execute; `1` = return `(Ordinal, PartName, Definition)` and populate `@PlanJson`; `2` = populate `@PlanJson` only with zero result sets.
- `@PlanJson`: Optional `OUTPUT`. JSON array of planned statements when `@ShowPlan in (1, 2)`.

## Results and side effects

- When `@ShowPlan = 0`: returns no result set, populates `@PublicationID`, prints an informational message if unsupported tables were skipped, and deploys target prerequisites, missing tables, temporary interfaces, and `020-Sync` metadata.
- When `@ShowPlan = 1`: returns one result set (`Ordinal`, `PartName`, `Definition`) and populates `@PlanJson` without modifying objects or metadata.
- When `@ShowPlan = 2`: returns no result set and populates `@PlanJson` without modifying objects or metadata.
- Throws error `50000` on validation failures, missing target filegroups, interface name collisions, disabled source database Change Tracking (`@ShowPlan = 0`), or incompatible publication reuse.

## Transactions, permissions, and limits

- **Transaction ownership**: Sets `NOCOUNT, XACT_ABORT ON`. Opens short internal transactions only for registering `z.SyncConnection` and `z.SyncPublication`; deploys target prerequisites, tables, Change Tracking, and configs outside a long-lived transaction so `Prepare` can resume cleanly if interrupted.
- **Exclusions and unsupported objects**: Automatically excludes Service Broker objects, database-level DDL triggers, SQL Server's `cdc` schema/objects when CDC is enabled on source, and schema `z` / unused `PF_SchemaZ*` / `PS_SchemaZ*` when Schema Z is installed (`@ExcludeSchemaZ = null`). Unsupported tables (no PK, timestamp PK, memory-optimized, temporal, FileTable, graph, FILESTREAM, unsupported columns/indexes) are skipped with informational messages and recorded in `z.SyncPublication.Description` (`UnsupportedTables`). See [Architecture and limitations](../architecture.md#supported-objects-filegroup-mapping-exclusions-and-limits).
- **Permissions**: Requires `db_owner` (or equivalent DDL, `VIEW DEFINITION`, `ALTER` on source tables for Change Tracking, and write access to `020-Sync` metadata tables).

## Example

```sql
declare @PubID int;

exec z.usp_CopyDatabasePrepare
	@SourceDatabaseName = N'AppDB',
	@TargetDatabaseName = N'AppDB_Copy',
	@PublicationName = N'Copy_AppDB_To_AppDB_Copy',
	@PublicationID = @PubID output;
```

## Dependencies

`z.fn_ResolveDatabaseName`, `z.fn_SyncGetConfigName`, `z.SeqSyncConfig`, `z.SeqSyncPublication`, `z.SyncConfig`, `z.SyncConnection`, `z.SyncFilter`, `z.SyncProgress`, `z.SyncPublication`, `z.usp_CopyPartitionFunction`, `z.usp_CopyPartitionScheme`, `z.usp_CopySchema`, `z.usp_CopySqlModule`, `z.usp_CopyTableSchema`, `z.usp_CopyUserType`, `z.usp_CopyXmlSchemaCollection`, `z.usp_SyncGenerateScripts`, `z.usp_SyncGetTableSchema`, `z.usp_UpdateSyncProgress`.
