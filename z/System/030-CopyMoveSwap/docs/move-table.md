# Online Table Rebuild & Move (`z.usp_MoveTable*`)

[CopyMoveSwap](readme.md) | [System documentation](../../docs/readme.md)

## Online Table Rebuild & Move Workflow (`z.usp_MoveTable*`)

Use the four-step Change Tracking workflow when live writes must continue while a replacement table is created, seeded with indexes in place, and kept caught up before a brief locked cutover:

1. Enable database-level Change Tracking once on the target database (`ALTER DATABASE ... SET CHANGE_TRACKING = ON`).
2. Call [`z.usp_MoveTablePrepare`](#zusp_movetableprepare) for each table in a named publication campaign (`z.SyncPublication`). It creates the replacement table with all indexes via [`z.usp_CopyTableSchema`](../../docs/reference/schema-copy.md), enables table-level Change Tracking if not already enabled, deploys the temporary Sync `_Interface` view and trigger, and seeds [`020-Sync`](../../020-Sync/docs/readme.md) metadata (`z.SyncProgress.Param5 = 'Prepared'`).
3. Call [`z.usp_MoveTableSync`](#zusp_movetablesync) outside any transaction (once for initial load, and repeatedly as needed on a schedule) to copy rows and incremental changes online.
4. Preview with [`z.usp_MoveTableCutover`](#zusp_movetablecutover) (`@ShowPlan = 1`) and execute the lossless cutover inside a caller transaction: it waits for in-flight Sync ticks on transaction-scoped Sync semaphores, drains remaining online changes, takes deterministic `object_id`-ordered `TABLOCKX, HOLDLOCK` locks, runs one final guaranteed delta pass, copies permissions and ownership, swaps the table(s), drops temporary `v_<Table>_z_Interface` views, and marks the config(s) `'Swapped'`.
5. Call [`z.usp_MoveTableCleanup`](#zusp_movetablecleanup) inside a caller transaction either to cancel an unswapped preparation (dropping temporary views/shadow tables and marking `'Cancelled'`) or to drop retained post-cutover backup tables (`@DropBackupTable = 1`) and disable the publication.

### Online Workflow Quick Start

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

-- 3. Lossless cutover (caller transaction required when @ShowPlan = 0)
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

-- 4. Later, drop retained backup table(s) and disable the swap publication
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

### Shared State, Locking & Transaction Rules

- **Metadata reuse (`020-Sync`)**: Swap and filegroup move campaigns reuse `z.SyncPublication`, `z.SyncConnection`, `z.SyncConfig`, `z.SyncProgress`, and `z.SyncHistory` with no extra metadata tables. `z.SyncPublication.SourceTransactionIsolationLevel` must not be `'read uncommitted'` (default `'read committed'`; `'snapshot'` and stronger isolation levels are supported). `z.SyncConfig` stores the quoted source table in `Param1`, quoted replacement shadow table in `Param2`, and quoted `v_<Replacement>_z_Interface` view in `TargetObject`. `z.SyncProgress` tracks Change Tracking watermarks in `Param3`/`Param4`, lifecycle state in `Param5` (`'Prepared'` → `'Swapped'` or `'Cancelled'`), and the resolved backup table name in `Param6` (when `@DropBackupTable = 0`). `MoveFileGroup` campaigns store JSON campaign metadata (`Kind`, `SourceFileGroup`, `TargetFileGroup`, `PartitionSchemes`, and optionally `UnsupportedObjects`) in `z.SyncPublication.Description`.
- **Transaction ownership**: `z.usp_MoveTablePrepare` and `z.usp_MoveFileGroupPrepare` have no internal transaction control and do not require an active caller transaction; callers may run them outside a transaction (recommended for multi-table campaigns so `ALTER TABLE ... ENABLE CHANGE_TRACKING` `Sch-M` locks are released per table and interrupted runs can resume cleanly) or wrap them in an outer transaction when all-or-nothing rollback is desired. `z.usp_MoveTableCutover` (`@ShowPlan = 0`), `z.usp_MoveTableCleanup` (`@ShowPlan = 0`), and their `z.usp_MoveFileGroup*` wrappers require an active caller-initiated transaction (`@@trancount > 0`), set `SET XACT_ABORT ON`, use an internal `SAVE TRANSACTION` (`if xact_state() = 1 rollback tran <savepoint>; throw;` in `CATCH`), and never open, commit, or roll back the outer transaction. `z.usp_MoveTableSync` and `z.usp_MoveFileGroupSync` reject active transactions (`@@trancount > 0`) and `IMPLICIT_TRANSACTIONS ON`, matching `z.usp_SyncPublication`.
- **Locking & semaphores**: None of the swap or move procedures accept lock-timeout parameters or modify `SET LOCK_TIMEOUT`; table locks respect the caller session's `LOCK_TIMEOUT`. If concurrent sessions may block `TABLOCKX` during `Cutover`, callers may optionally invoke [`z.usp_RemoveBlocker`](../../docs/reference/remove-blocker.md) right before `BEGIN TRAN` in the same batch (requires SQL Agent and terminates blocking user sessions, rolling back their open work). Publication-wide `z.usp_MoveTableSync` and `z.usp_MoveFileGroupSync` delegate to [`z.usp_SyncPublication`](../../020-Sync/docs/reference/z.usp_SyncPublication.md) (using the non-blocking `z.SyncPublication:<PublicationID>` semaphore and `010-Jobs` WorkerPool when more than one effective worker is needed), while single-table/single-config `z.usp_MoveTableSync` calls invoke `z.usp_SyncOne` directly (`z.Sync:<ConfigID>` semaphore). `z.usp_MoveTableCutover` and `z.usp_MoveTableCleanup` acquire transaction-scoped Sync semaphores (`z.Sync:<ConfigID>`, `@LockTimeout = -1`) in deterministic `ConfigID` order to wait for in-flight Sync ticks to finish.

## `z.usp_MoveTablePrepare`

Source: [z.usp_MoveTablePrepare.sql](../modules/1070%20Procedures/z.usp_MoveTablePrepare.sql)

Creates or reuses a swap `z.SyncPublication`, registers or reuses a same-instance `z.SyncConnection` when `@DatabaseName` differs from the current database, creates `@Replacement` upfront with all indexes via `z.usp_CopyTableSchema`, enables table-level Change Tracking on the source table, deploys only the temporary `v_<Replacement>_z_Interface` view and `INSTEAD OF INSERT` trigger, inserts the `ChangeTracking` `z.SyncConfig`, and seeds `z.SyncProgress` with `Param5 = N'Prepared'`.

### Parameters

| Parameter | Type | Default | Description |
| --- | --- | --- | --- |
| `@PublicationName` | `nvarchar(128)` | `null` | Optional campaign name for `z.SyncPublication`. When both `@PublicationName` and `@PublicationID` are `null`, a unique publication name is generated and its ID is returned via `@PublicationID`. Reuses an existing active swap publication targeting the same database connection, or reactivates an idle inactive swap publication with no active configs (requiring the same database connection when historical configs exist; non-swap Sync publications cannot be reused). |
| `@PublicationID` | `int` `output` | `null` | Existing or newly created `z.SyncPublication.PublicationID`. |
| `@TableName` | `nvarchar(max)` | *(required)* | Existing source user table (one- or two-part name) in the target database; must have a primary key and no encrypted/CLR DML triggers. |
| `@Replacement` | `nvarchar(max)` `output` | `null` | Optional one- or two-part replacement shadow table name in the same schema (up to 110 characters for the table identifier so generated trigger names fit 128 characters). When `null`, auto-names `<SourceTable>_Swap_<yyyyMMddHHmmss>_<ffffff>` and returns the quoted `[schema].[table]` name. |
| `@FileGroupOrPartitionScheme` | `nvarchar(128)` | `null` | Passed to `z.usp_CopyTableSchema` to override target filegroup or `PartitionScheme(Column)`. |
| `@DataCompression` | `varchar(20)` | `null` | Passed to `z.usp_CopyTableSchema` (`NONE`, `ROW`, `PAGE`, `COLUMNSTORE`, `COLUMNSTORE_ARCHIVE`). |
| `@BatchSize` | `int` | `1500` | Sync batch size (`> 0` for API cursor pagination; `0` for direct unpaginated copy). |
| `@InitDeltaIntervalInSecond` | `int` | `0` | Optional interleaved delta interval in seconds during initial load (`0` disables interleaving). |
| `@SourceTransactionIsolationLevel` | `varchar(32)` | `'read committed'` | Isolation level applied during `z.usp_MoveTableSync` (`'read committed'`, `'repeatable read'`, `'snapshot'`, or `'serializable'`; `'read uncommitted'` is rejected). |
| `@DatabaseName` | `nvarchar(max)` | `null` | Target database on the same SQL Server instance (`null` defaults to current database; bracketed-first resolution matching `z.usp_SwapTable`). |
| `@ConfigID` | `int` `output` | `null` | Newly created `z.SyncConfig.ConfigID`. |

### Behavior & Prerequisites

- Has no internal transaction control and does not require a caller transaction (and has no `@ShowPlan` parameter). Callers may wrap it in an outer transaction for all-or-nothing rollback or execute it outside a transaction so `ALTER TABLE ... ENABLE CHANGE_TRACKING` only holds a brief `Sch-M` lock on that table (running outside a transaction may leave partial objects such as a shadow table or publication if a later step fails).
- Database-level Change Tracking must already be enabled on `@DatabaseName`; if table-level Change Tracking is not already enabled on `@TableName`, `z.usp_MoveTablePrepare` enables it (briefly acquiring a `Sch-M` lock on `@TableName`), letting SQL Server raise its native error if database-level Change Tracking is disabled. `z.usp_MoveTableCleanup` does not disable Change Tracking afterward; disable it manually if no longer needed.
- Does not copy permissions or ownership during preparation (deferred to `z.usp_MoveTableCutover` right before swapping).
- Rejects preparing a second concurrent active `'Prepared'` swap on the same source table in the same database.
- Source tables must not already contain a column named `__$IsDeleted` (reserved as the delete-marker column in generated Sync `v_<Table>_z_Interface` views and triggers).
- The generated `TRI_v_<Replacement>_z_Interface` trigger leaves non-PK unique-key conflict pre-delete statements commented out by default (matching `020-Sync`). If live traffic transfers secondary unique-key values between primary keys during an active swap, review and uncomment that conflict-delete block in `TRI_v_<Replacement>_z_Interface` after `z.usp_MoveTablePrepare` and before running `z.usp_MoveTableSync` (filtered unique indexes are not included in that commented block).

## `z.usp_MoveTableSync`

Source: [z.usp_MoveTableSync.sql](../modules/1070%20Procedures/z.usp_MoveTableSync.sql)

Synchronizes active `'Prepared'` configs matching the selector: whole-publication calls (`@PublicationID` or `@PublicationName` without `@TableName` or `@ConfigID`) delegate to [`z.usp_SyncPublication`](../../020-Sync/docs/reference/z.usp_SyncPublication.md); single-table (`@TableName`) or single-config (`@ConfigID`) calls invoke `z.usp_SyncOne` directly.

### Parameters

| Parameter | Type | Default | Description |
| --- | --- | --- | --- |
| `@PublicationID` | `int` | `null` | Target publication ID (primary campaign selector). |
| `@PublicationName` | `nvarchar(128)` | `null` | Target publication name. |
| `@TableName` | `nvarchar(max)` | `null` | Optional source table filter (one- or two-part name) or standalone selector when unique across active prepared swaps. |
| `@ConfigID` | `int` | `null` | Direct `z.SyncConfig.ConfigID` selector. |
| `@RaiseError` | `bit` | `0` | When `0`, errors are recorded in `z.SyncProgress` and remaining tables continue. When `1`, publication-wide runs finish the pass and raise summary error `50000` via `z.usp_SyncPublication`; single-table/single-config runs rethrow immediately via `z.usp_SyncOne`. |

### Behavior

- Rejects active caller transactions (`@@trancount > 0`) and `IMPLICIT_TRANSACTIONS ON`, matching `z.usp_SyncPublication`.
- Whole-publication runs execute through `z.usp_SyncPublication` using `z.SyncPublication.MaxInitializationTasks` and `MaxIncrementalTasks` (default `3` each; runs inline without SQL Server Agent only when total effective workers across the initialization and incremental groups equal `1`—a mixed publication with both initialization and incremental configs still requires SQL Server Agent even when both limits are `1`; for Agent-free runs on individual tables, target `@TableName` or `@ConfigID`). Overlapping publication runs are skipped cleanly via `z.SyncPublication:<PublicationID>`, and busy configs held by another Sync session are skipped cleanly via `z.usp_SyncOne`'s non-blocking `@LockTimeout = 0` semaphore.
- If the publication or config exists but has no remaining active `'Prepared'` configs, returns cleanly without error.
- Keeping Change Tracking retention from expiring (and avoiding disabling Change Tracking or truncating source tables during an active swap) is the caller's responsibility; `z.usp_MoveTableSync` delegates to `z.usp_SyncPublication` / `z.usp_SyncOne` (whose `ChangeTracking` filter clamps an expired watermark upward). Configure adequate Change Tracking retention and set `@InitDeltaIntervalInSecond > 0` in `z.usp_MoveTablePrepare` for long initial loads.

## `z.usp_MoveTableCutover`

Source: [z.usp_MoveTableCutover.sql](../modules/1070%20Procedures/z.usp_MoveTableCutover.sql)

Performs lossless online cutover of a single prepared table or an entire multi-table swap publication inside a caller-initiated transaction.

### Parameters

| Parameter | Type | Default | Description |
| --- | --- | --- | --- |
| `@PublicationID` | `int` | `null` | Target publication ID. |
| `@PublicationName` | `nvarchar(128)` | `null` | Target publication name. |
| `@TableName` | `nvarchar(max)` | `null` | Optional source table filter (one- or two-part name) to cut over one table or uniquely target a prepared table. |
| `@ConfigID` | `int` | `null` | Direct `z.SyncConfig.ConfigID` selector. |
| `@BackupTableName` | `nvarchar(128)` | `null` | Optional custom unqualified backup table name when cutting over a single table (rejected when targeting multiple tables). |
| `@BackupTables` | `nvarchar(max)` `output` | `null` | Returns a JSON array (`[{"TableName", "Replacement", "BackupTableName"}, ...]`) containing each swapped pair and its resolved backup table name. |
| `@DropBackupTable` | `bit` | `0` | Passed to `z.usp_SwapTable` / `z.usp_SwapTables`. When `0`, retained backup table names are recorded in `z.SyncProgress.Param6`; when `1`, backup tables are dropped in the swap transaction and `Param6` is `null`. |
| `@WithCheck` | `bit` | `1` | Passed to `z.usp_SwapTable` / `z.usp_SwapTables` (`1` validates originally trusted enabled CHECK and FK constraints with `WITH CHECK`; `0` recreates all with `WITH NOCHECK`). |
| `@FinalSyncIterations` | `int` | `3` | Maximum pre-lock online drain delta passes before acquiring `TABLOCKX`; stops early when a pass delivers `0` rows (`0` skips pre-lock drain passes and relies solely on the final locked delta pass). |
| `@ShowPlan` | `bit` | `0` | When `1`, validates readiness, populates `@BackupTables`, and returns the ordered cutover plan (`Ordinal`, `PartName`, `Definition`) without acquiring locks or modifying data. |

### Behavior

1. When `@ShowPlan = 0`, requires an active caller transaction (`@@trancount > 0`) running under `READ COMMITTED` (including RCSI), `REPEATABLE READ`, or `SERIALIZABLE` (`READ UNCOMMITTED` and `SNAPSHOT` are rejected so pre-lock online drains cannot read uncommitted rows and pinned transaction-level snapshots cannot hide rows committed before `TABLOCKX`), and validates readiness: every targeted config must have `Param5 = 'Prepared'`, `IsInitializationCompleted = 1`, `ErrorCount = 0`, `CurrentError is null`, `EndDate is not null`, and a Change Tracking watermark not older than `change_tracking_min_valid_version`.
2. When `@ShowPlan = 0`, acquires transaction-scoped `z.Sync:<ConfigID>` semaphores (`@LockTimeout = -1`) in deterministic `ConfigID` order, re-validates settled `z.SyncProgress` state, runs up to `@FinalSyncIterations` online drain delta passes via `z.usp_SyncOne` (skipping configs already at `change_tracking_current_version()`), acquires the shared `z.usp_SwapTable` applock (`@LockTimeout = 0`) and deterministic `object_id`-ordered `TABLOCKX, HOLDLOCK` across all sources, replacements, and external FK tables, and executes one final guaranteed delta pass via `z.usp_SyncOne` under those locks.
3. Copies object/column permissions and explicit ownership onto each replacement that has explicit ownership or object/column permissions via `z.usp_CopyObjectPermission (@ReplaceExisting = 1)` (skipping no-op calls when neither source nor replacement has explicit ownership or `class = 1` permissions), swaps via `z.usp_SwapTable` (1 table) or `z.usp_SwapTables` (multi-table batch), drops temporary `v_<Replacement>_z_Interface` view(s) and their triggers, disables `z.SyncConfig` (`IsActive = 0`), updates `z.SyncProgress` (`Param5 = N'Swapped'`, `Param6`), and sets `@BackupTables`.
4. Tables referenced by `WITH SCHEMABINDING` indexed views must have those indexed views dropped beforehand and recreated afterward inside the same caller transaction around `z.usp_MoveTableCutover`.

## `z.usp_MoveTableCleanup`

Source: [z.usp_MoveTableCleanup.sql](../modules/1070%20Procedures/z.usp_MoveTableCleanup.sql)

Removes temporary Sync swap artifacts (and optionally retained post-cutover backup tables) and disables finished or cancelled Swap metadata without deleting publication/config history or disabling Change Tracking or CDC.

### Parameters

| Parameter | Type | Default | Description |
| --- | --- | --- | --- |
| `@PublicationID` | `int` | `null` | Target publication ID. |
| `@PublicationName` | `nvarchar(128)` | `null` | Target publication name. |
| `@TableName` | `nvarchar(max)` | `null` | Optional source table filter (one- or two-part name) or single-table selector. |
| `@ConfigID` | `int` | `null` | Direct `z.SyncConfig.ConfigID` selector. |
| `@DropBackupTable` | `bit` | `0` | When `1`, drops any existing retained backup table recorded in `z.SyncProgress.Param6` for configs where `Param5 = 'Swapped'`, and clears `Param6`. Ignored for unswapped `'Prepared'` or `'Cancelled'` configs. |
| `@ShowPlan` | `bit` | `0` | When `1`, returns the ordered cleanup plan (`Ordinal`, `PartName`, `Definition`) without acquiring locks or modifying objects or metadata. |

### Behavior

- Requires an active caller transaction (`@@trancount > 0`) when `@ShowPlan = 0`.
- Acquires transaction-scoped `z.Sync:<ConfigID>` semaphores (`@LockTimeout = -1`) in deterministic `ConfigID` order before dropping `v_<Replacement>_z_Interface` views/triggers, unswapped shadow tables (`Param5 = 'Prepared'`), and eligible retained backup tables (`Param5 = 'Swapped'` and `@DropBackupTable = 1`).
- Disables targeted `z.SyncConfig` rows (`IsActive = 0`, setting `Param5 = N'Cancelled'` on unswapped configs) and disables `z.SyncPublication` (`IsActive = 0`) when targeting the whole publication or when no active configs remain.
- Retains all `z.SyncPublication`, `z.SyncConfig`, `z.SyncProgress`, and `z.SyncHistory` rows and never disables database or table Change Tracking or CDC.
- Drops `v_<Replacement>_z_Interface` views and shadow tables only for configs still in `Param5 = 'Prepared'`, so repeating `z.usp_MoveTableCleanup` on a `'Cancelled'` or `'Swapped'` campaign does not affect a newer campaign that reused the same explicit `@Replacement` name.


## Internal Helper

- `z.usp_MoveEnsurePublication` ([source](../modules/1070%20Procedures/z.usp_MoveEnsurePublication.sql)): resolves or registers the local same-instance `z.SyncConnection` and `z.SyncPublication`.
