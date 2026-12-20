# Database Copy (`z.usp_CopyDatabase*`)

[CopyMoveSwap](readme.md) | [System documentation](../../docs/readme.md)

Use the four-step database copy workflow to copy a source database into a pre-created target database on the same SQL Server instance using Change Tracking (`020-Sync`) for data transfer and reusable scripting primitives for schema, storage, code, security, and extended-property deployment.

## Workflow Overview

1. **Prerequisites**:
   - Create the target database on the same SQL Server instance with any non-default `ROWS` filegroups required by objects being copied.
   - Enable database-level Change Tracking on `@SourceDatabaseName` (`ALTER DATABASE ... SET CHANGE_TRACKING = ON`).
2. **Prepare ([`z.usp_CopyDatabasePrepare`](#zusp_copydatabaseprepare))**:
   - Validates required non-default `ROWS` filegroups (using the target database's collation) and checks upfront that no existing source or target objects collide with planned `v_<Table>_z_Interface` / `TRI_v_<Table>_z_Interface` names before creating any object.
   - Creates missing schemas, XML schema collections, alias types, all non-SchemaZ partition functions and `ROWS` partition schemes, computed-column scalar UDFs, and missing tables with all indexes, XML indexes, and per-partition compression (deferring `DEFAULT` constraints and sequences to `Finalize`, and preserving any pre-existing target tables untouched).
   - Enables table-level Change Tracking on source tables, deploys temporary `v_<Table>_z_Interface` views/triggers in target, and registers `020-Sync` `ChangeTracking` configs in descending `RowCount` order.
   - Safely re-runnable: skips already-existing target tables and already-prepared active configs without resetting `z.SyncProgress`. Re-running `Prepare` against a `Finalized` or `Cancelled` publication reactivates it and prepares a fresh sync pass.
3. **Sync ([`z.usp_CopyDatabaseSync`](#zusp_copydatabasesync))**:
   - Runs outside any caller transaction (`@@trancount = 0`, `IMPLICIT_TRANSACTIONS OFF`) across active `'Prepared'` configs via [`z.usp_SyncPublication`](../../020-Sync/docs/reference/z.usp_SyncPublication.md) (concurrent `010-Jobs` WorkerPool per `z.SyncPublication.MaxInitializationTasks` / `MaxIncrementalTasks`, with an inline single-worker fast path). Run once for initial load and repeatedly to catch up incremental changes.
4. **Finalize ([`z.usp_CopyDatabaseFinalize`](#zusp_copydatabasefinalize))**:
   - **Operational requirement — no concurrent source writes**: `Finalize` does **not** acquire source table locks. The caller must guarantee no concurrent writes occur on `@SourceDatabaseName` while `Finalize` runs.
   - **Phase A (Data finish)**: validates readiness on all `'Prepared'` configs (rejecting concurrent active publication sync), runs one final `z.usp_SyncPublication` delta pass, drops campaign-owned temporary `v_<Table>_z_Interface` views/triggers in target, marks configs `'Finalized'`, and disables the publication.
   - **Phase B (Metadata finish)** in dependency order:
     1. Advance-only table `IDENTITY` synchronization (`z.usp_CopyTableIdentity`).
     2. Database principals, role memberships, and explicit schema/role ownership (`z.usp_CopyDatabasePrincipal`).
     3. XML schema collections, user-defined alias and table types, sequences restarted to source exact values (`@SyncCurrentValue = 1`), and synonyms.
     4. `FOREIGN KEY` constraints (`@WithCheck = 1` default).
     5. Dependency-ordered views, functions, stored procedures, indexed views (delegated to `z.usp_CopyIndexedView` at their topological position with mapped filegroups, per-partition compression, and disabled index preservation so `WITH (NOEXPAND)` callers compile), and DML triggers (`ANSI_NULLS`/`QUOTED_IDENTIFIER`, disabled state, `sp_settriggerorder`). Database-level DDL triggers are excluded (use standalone `z.usp_CopySqlModule @ObjectTypes = N'DDL'` if needed).
     6. `DEFAULT` constraints and `CHECK` constraints (`@WithCheck = 1` default, deployed after sequences and SQL modules so sequence-backed and UDF-backed constraints succeed on the first pass).
     7. Explicit ownership (`ALTER AUTHORIZATION`) and non-Service-Broker permissions across all securable classes (`z.usp_CopyUserPermission`).
     8. Extended properties (`z.usp_CopyExtendedProperty`, excluding Service Broker and database-level DDL triggers).
   - Safely re-runnable: once Phase A finishes, re-running `Finalize` skips Phase A and re-runs idempotent Phase B. Note that `z.usp_CopySequence @SyncCurrentValue = 1` sets sequences to Source's exact value, so re-running `Finalize` after Target begins taking writes will reset target sequences back to Source's value.
5. **Cleanup ([`z.usp_CopyDatabaseCleanup`](#zusp_copydatabasecleanup))**:
   - Aborts an unfinished campaign by dropping **only** campaign-owned temporary `v_<Table>_z_Interface` views/triggers in target and disabling the campaign's `z.SyncConfig` and `z.SyncPublication` rows. Never drops target tables or disables Change Tracking.

## Quick Start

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
```

## Filegroup Mapping & Exclusions

- **Filegroup mapping**: Source `DEFAULT` filegroup (`is_default = 1`) maps to target `DEFAULT` filegroup (`is_default = 1`) regardless of name. Non-default source `ROWS` filegroups required by tables being created, all non-SchemaZ `ROWS` partition schemes (including `NEXT USED` slots), or indexed views map by name (using the target database's collation) to writable target `ROWS` filegroups (`type = 'FG'`, `is_read_only = 0`) and fail validation upfront if missing or read-only.
- **Pre-existing target tables**: If a table already exists in `@TargetDatabaseName` (matched using the target database's collation), `Prepare` never drops, alters, or redeploys it and uses it as-is for Sync (when source has a valid non-timestamp primary key).
- **Schema `z`, Service Broker, CDC, & DB DDL Triggers**: Service Broker objects/permissions/extended properties and database-level DDL triggers (`parent_class = 0`) are excluded from `CopyDatabase`. When Change Data Capture is enabled on `@SourceDatabaseName` (`is_cdc_enabled = 1`), SQL Server's built-in `cdc` schema, `cdc` user, generated `cdc` capture functions, and `cdc` permissions/extended properties are excluded automatically. When Schema Z is installed in `@SourceDatabaseName` (`@ExcludeSchemaZ = null` default), schema `z` and unused `PF_SchemaZ*`/`PS_SchemaZ*` are skipped automatically (redeploy Schema Z via `Deploy.ps1` if desired).
- **Unsupported objects**: Tables without a primary key or with timestamp PKs, memory-optimized, temporal, FileTable, graph, FILESTREAM tables, sparse/masked/encrypted/rule-bound/legacy `ANSI_PADDING OFF` columns, full-text indexes, XML compression, ordered columnstore, selective XML indexes, encrypted/CLR modules, orphaned SQL users, contained password users, application roles, and certificate/key users are skipped with informational messages without failing the rest of the copy.

## `z.usp_CopyDatabasePrepare`

Source: [z.usp_CopyDatabasePrepare.sql](../modules/1070%20Procedures/z.usp_CopyDatabasePrepare.sql)

| Parameter | Type | Default | Description |
| --- | --- | --- | --- |
| `@SourceDatabaseName` | `nvarchar(max)` | *(required)* | Source database on the local instance (database-level Change Tracking required when `@ShowPlan = 0`). |
| `@TargetDatabaseName` | `nvarchar(max)` | *(required)* | Pre-created distinct target database on the local instance. |
| `@PublicationName` | `nvarchar(128)` | `null` | Optional `z.SyncPublication.Name` (auto-generated when both `@PublicationName` and `@PublicationID` are `null`). |
| `@PublicationID` | `int` `output` | `null` | Existing or newly created `z.SyncPublication.PublicationID`. |
| `@DataCompression` | `varchar(20)` | `null` | Optional compression override (`NONE`, `ROW`, `PAGE`, `COLUMNSTORE`, `COLUMNSTORE_ARCHIVE`). `null` preserves source per-partition compression. |
| `@BatchSize` | `int` | `1500` | Sync batch size (`0` = unpaginated). |
| `@InitDeltaIntervalInSecond` | `int` | `0` | Optional interleaved delta interval during initial load. |
| `@SourceTransactionIsolationLevel` | `varchar(32)` | `'read committed'` | Isolation level for `z.usp_CopyDatabaseSync` (`'read uncommitted'` is rejected). |
| `@ExcludeSchemaZ` | `bit` | `null` | `null` auto-skips schema `z` when Schema Z is installed in source; `1` forces skip; `0` includes `z`. |
| `@ShowPlan` | `tinyint` | `0` | `0` = execute; `1` = return `(Ordinal, PartName, Definition)` and populate `@PlanJson`; `2` = populate `@PlanJson` only. |
| `@PlanJson` | `nvarchar(max)` `output` | `null` | JSON array of planned statements when `@ShowPlan in (1, 2)`. |

## `z.usp_CopyDatabaseSync`

Source: [z.usp_CopyDatabaseSync.sql](../modules/1070%20Procedures/z.usp_CopyDatabaseSync.sql)

Synchronizes active `'Prepared'` configs via [`z.usp_SyncPublication`](../../020-Sync/docs/reference/z.usp_SyncPublication.md) outside any caller transaction (`@@trancount = 0`, `IMPLICIT_TRANSACTIONS OFF`). Concurrency is controlled by `z.SyncPublication.MaxInitializationTasks` and `MaxIncrementalTasks` (default `3` each, requiring SQL Server Agent when total effective workers across both groups exceed `1`, or running inline when `1`).

| Parameter | Type | Default | Description |
| --- | --- | --- | --- |
| `@PublicationID` | `int` | `null` | Target `CopyDatabase` publication ID. |
| `@PublicationName` | `nvarchar(128)` | `null` | Target `CopyDatabase` publication name. |
| `@RaiseError` | `bit` | `0` | Passed to `z.usp_SyncPublication` (`0` records errors in `z.SyncProgress` and continues; `1` raises summary error `50000` after the pass if any config failed). |

## `z.usp_CopyDatabaseFinalize`

Source: [z.usp_CopyDatabaseFinalize.sql](../modules/1070%20Procedures/z.usp_CopyDatabaseFinalize.sql)

Executes Phase A (final `z.usp_SyncPublication` pass without source locks, rejecting if publication sync is already running, followed by campaign-owned `v_<Table>_z_Interface` cleanup and identity sync) and Phase B (idempotent metadata deployment) outside any caller transaction (`@@trancount = 0`, `IMPLICIT_TRANSACTIONS OFF` when `@ShowPlan = 0`).

| Parameter | Type | Default | Description |
| --- | --- | --- | --- |
| `@PublicationID` | `int` | `null` | Target `CopyDatabase` publication ID. |
| `@PublicationName` | `nvarchar(128)` | `null` | Target `CopyDatabase` publication name. |
| `@WithCheck` | `bit` | `1` | `1` validates originally trusted enabled CHECK and FK constraints with `WITH CHECK`; `0` uses `WITH NOCHECK`. |
| `@ContinueOnError` | `bit` | `1` | `1` catches non-fatal metadata errors and prints warnings; `0` rethrows immediately. |
| `@ShowPlan` | `tinyint` | `0` | `0` = execute; `1` = return `(Ordinal, PartName, Definition)` and populate `@PlanJson`; `2` = populate `@PlanJson` only. |
| `@PlanJson` | `nvarchar(max)` `output` | `null` | JSON array of planned statements when `@ShowPlan in (1, 2)`. |

## `z.usp_CopyDatabaseCleanup`

Source: [z.usp_CopyDatabaseCleanup.sql](../modules/1070%20Procedures/z.usp_CopyDatabaseCleanup.sql)

Drops only campaign-owned temporary `v_<Table>_z_Interface` views/triggers in target for unfinalized `'Prepared'` configs, marks them `'Cancelled'`, and disables configs and the publication without dropping target tables or disabling Change Tracking.

| Parameter | Type | Default | Description |
| --- | --- | --- | --- |
| `@PublicationID` | `int` | `null` | Target `CopyDatabase` publication ID. |
| `@PublicationName` | `nvarchar(128)` | `null` | Target `CopyDatabase` publication name. |
| `@ShowPlan` | `tinyint` | `0` | `0` = execute; `1` = return `(Ordinal, PartName, Definition)` and populate `@PlanJson`; `2` = populate `@PlanJson` only. |
| `@PlanJson` | `nvarchar(max)` `output` | `null` | JSON array of planned statements when `@ShowPlan in (1, 2)`. |

## Internal Helper

- `z.usp_CopyDatabaseResolvePublication` ([source](../modules/1070%20Procedures/z.usp_CopyDatabaseResolvePublication.sql)): validates and resolves a `CopyDatabase` `z.SyncPublication` and its local source/target databases.
