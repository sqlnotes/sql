# Swap

[System documentation](../../docs/readme.md)

Swap provides both standalone atomic table-swap procedures (`z.usp_SwapTable` and `z.usp_SwapTables`) and a Sync-backed online rebuild and swap workflow (`z.usp_SwapTablePrepare`, `z.usp_SwapTableSync`, `z.usp_SwapTableCutover`, and `z.usp_SwapTableCleanup`) that minimizes downtime while rebuilding tables, changing filegroups or partition schemes, or applying data compression. Copy object permissions and explicit ownership onto manually prepared replacement tables with [`z.usp_CopyObjectPermission`](../../010-Security/docs/reference/z.usp_CopyObjectPermission.md); the online `Cutover` procedure performs that copy automatically right before swapping.

## Online Rebuild & Swap Workflow

Use the four-step Change Tracking workflow when live writes must continue while a replacement table is created, seeded with indexes in place, and kept caught up before a brief locked cutover:

1. Enable database-level Change Tracking once on the target database (`ALTER DATABASE ... SET CHANGE_TRACKING = ON`).
2. Call [`z.usp_SwapTablePrepare`](#zusp_swaptableprepare) inside a caller transaction for each table in a named publication campaign (`z.SyncPublication`). It creates the replacement table with all indexes via [`z.usp_CopyTableSchema`](../../docs/reference/schema-copy.md), enables table-level Change Tracking, deploys the temporary Sync `_Interface` view and trigger, and seeds [`020-Sync`](../../020-Sync/docs/readme.md) metadata (`z.SyncProgress.Param5 = 'Prepared'`).
3. Call [`z.usp_SwapTableSync`](#zusp_swaptablesync) outside any transaction (once for initial load, and repeatedly as needed on a schedule) to copy rows and incremental changes online.
4. Preview with [`z.usp_SwapTableCutover`](#zusp_swaptablecutover) (`@ShowPlan = 1`) and execute the lossless cutover inside a caller transaction: it waits for in-flight Sync ticks on transaction-scoped Sync semaphores, drains remaining online changes, takes deterministic `object_id`-ordered `TABLOCKX, HOLDLOCK` locks, runs one final guaranteed delta pass, copies permissions and ownership, swaps the table(s), drops temporary `_Interface` views, and marks the config(s) `'Swapped'`.
5. Call [`z.usp_SwapTableCleanup`](#zusp_swaptablecleanup) inside a caller transaction either to cancel an unswapped preparation (dropping temporary views/shadow tables and marking `'Cancelled'`) or to drop retained post-cutover backup tables (`@DropBackupTable = 1`) and disable the publication.

### Online Workflow Quick Start

```sql
-- Prerequisite: database-level Change Tracking must already be enabled on AppDB.
-- alter database AppDB set change_tracking = on (change_retention = 2 days, auto_cleanup = on);

declare @PubID int, @ConfigID int, @Replacement nvarchar(max), @BackupTables nvarchar(max);

-- 1. Prepare replacement table on FG_Swap with PAGE compression (caller transaction required)
begin try
	begin tran;
	exec z.usp_SwapTablePrepare
		@PublicationName = N'RebuildOrders',
		@PublicationID = @PubID output,
		@TableName = N'dbo.Orders',
		@Replacement = @Replacement output,
		@FileGroupOrPartitionScheme = N'FG_Swap',
		@DataCompression = 'PAGE',
		@DatabaseName = N'AppDB',
		@ConfigID = @ConfigID output;
	commit;
end try
begin catch
	if @@trancount > 0 rollback;
	throw;
end catch;

-- 2. Initial load + incremental catch-up ticks (must run with @@trancount = 0)
exec z.usp_SwapTableSync @PublicationID = @PubID, @RaiseError = 1;
exec z.usp_SwapTableSync @PublicationID = @PubID, @RaiseError = 1;

-- 3. Lossless cutover (caller transaction required when @ShowPlan = 0)
begin try
	begin tran;
	exec z.usp_SwapTableCutover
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
	exec z.usp_SwapTableCleanup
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

- **Metadata reuse (`020-Sync`)**: Swap campaigns reuse `z.SyncPublication`, `z.SyncConnection`, `z.SyncConfig`, `z.SyncProgress`, and `z.SyncHistory` with no extra metadata tables. `z.SyncPublication.SourceTransactionIsolationLevel` must not be `'read uncommitted'` (default `'read committed'`; `'snapshot'` and stronger isolation levels are supported). `z.SyncConfig` stores the quoted source table in `Param1`, quoted replacement shadow table in `Param2`, and quoted `_Interface` view in `TargetObject`. `z.SyncProgress` tracks Change Tracking watermarks in `Param3`/`Param4`, lifecycle state in `Param5` (`'Prepared'` → `'Swapped'` or `'Cancelled'`), and the resolved backup table name in `Param6` (when `@DropBackupTable = 0`).
- **Transaction ownership**: `z.usp_SwapTablePrepare`, `z.usp_SwapTableCutover` (`@ShowPlan = 0`), and `z.usp_SwapTableCleanup` (`@ShowPlan = 0`) require an active caller-initiated transaction (`@@trancount > 0`), set `SET XACT_ABORT ON`, use an internal `SAVE TRANSACTION` (`if xact_state() = 1 rollback tran <savepoint>; throw;` in `CATCH`), and never open, commit, or roll back the outer transaction. `z.usp_SwapTableSync` rejects active transactions (`@@trancount > 0`), matching `z.usp_SyncOne`.
- **Locking & semaphores**: None of the swap procedures accept lock-timeout parameters or modify `SET LOCK_TIMEOUT`; table locks respect the caller session's `LOCK_TIMEOUT`. `z.usp_SwapTableSync` uses Sync's non-blocking `@LockTimeout = 0` session semaphore to skip busy configs, while `z.usp_SwapTableCutover` and `z.usp_SwapTableCleanup` acquire transaction-scoped Sync semaphores (`z.Sync:<ConfigID>`, `@LockTimeout = -1`) in deterministic `ConfigID` order to wait for in-flight Sync ticks to finish.

## `z.usp_SwapTablePrepare`

Source: [z.usp_SwapTablePrepare.sql](../modules/1070%20Procedures/z.usp_SwapTablePrepare.sql)

Creates or reuses a swap `z.SyncPublication`, registers or reuses a same-instance `z.SyncConnection` when `@DatabaseName` differs from the current database, creates `@Replacement` upfront with all indexes via `z.usp_CopyTableSchema`, enables table-level Change Tracking on the source table, deploys only the temporary `_Interface` view and `INSTEAD OF INSERT` trigger, inserts the `ChangeTracking` `z.SyncConfig`, and seeds `z.SyncProgress` with `Param5 = N'Prepared'`.

### Parameters

| Parameter | Type | Default | Description |
| --- | --- | --- | --- |
| `@PublicationName` | `nvarchar(128)` | `null` | Optional campaign name for `z.SyncPublication`. When both `@PublicationName` and `@PublicationID` are `null`, a unique publication name is generated and its ID is returned via `@PublicationID`. Reuses an existing active swap publication targeting the same database connection, or reactivates an idle inactive swap publication with no active configs (requiring the same database connection when historical configs exist; non-swap Sync publications cannot be reused). |
| `@PublicationID` | `int` `output` | `null` | Existing or newly created `z.SyncPublication.PublicationID`. |
| `@TableName` | `nvarchar(max)` | *(required)* | Existing source user table (one- or two-part name) in the target database; must have a primary key and no encrypted/CLR DML triggers. |
| `@Replacement` | `nvarchar(max)` `output` | `null` | Optional one- or two-part replacement shadow table name in the same schema (up to 114 characters for the table identifier so generated trigger names fit 128 characters). When `null`, auto-names `<SourceTable>_Swap_<yyyyMMddHHmmss>_<ffffff>` and returns the quoted `[schema].[table]` name. |
| `@FileGroupOrPartitionScheme` | `nvarchar(128)` | `null` | Passed to `z.usp_CopyTableSchema` to override target filegroup or `PartitionScheme(Column)`. |
| `@DataCompression` | `varchar(20)` | `null` | Passed to `z.usp_CopyTableSchema` (`NONE`, `ROW`, `PAGE`, `COLUMNSTORE`, `COLUMNSTORE_ARCHIVE`). |
| `@BatchSize` | `int` | `1500` | Sync batch size (`> 0` for API cursor pagination; `0` for direct unpaginated copy). |
| `@InitDeltaIntervalInSecond` | `int` | `0` | Optional interleaved delta interval in seconds during initial load (`0` disables interleaving). |
| `@SourceTransactionIsolationLevel` | `varchar(32)` | `'read committed'` | Isolation level applied during `z.usp_SwapTableSync` (`'read committed'`, `'repeatable read'`, `'snapshot'`, or `'serializable'`; `'read uncommitted'` is rejected). |
| `@DatabaseName` | `nvarchar(max)` | `null` | Target database on the same SQL Server instance (`null` defaults to current database; bracketed-first resolution matching `z.usp_SwapTable`). |
| `@ConfigID` | `int` `output` | `null` | Newly created `z.SyncConfig.ConfigID`. |

### Behavior & Prerequisites

- Requires an active caller transaction (`@@trancount > 0`) and has no `@ShowPlan` parameter.
- Database-level Change Tracking must already be enabled on `@DatabaseName`; table-level Change Tracking is enabled inside the caller transaction (or left untouched if already enabled), letting SQL Server raise its native error if database-level Change Tracking is disabled.
- Does not copy permissions or ownership during preparation (deferred to `z.usp_SwapTableCutover` right before swapping).
- Rejects preparing a second concurrent active `'Prepared'` swap on the same source table in the same database.
- The generated `TRI_<Replacement>_Interface` trigger leaves non-PK unique-key conflict pre-delete statements commented out by default (matching `020-Sync`). If live traffic transfers secondary unique-key values between primary keys during an active swap, review and uncomment that conflict-delete block in `TRI_<Replacement>_Interface` after `z.usp_SwapTablePrepare` and before running `z.usp_SwapTableSync` (filtered unique indexes are not included in that commented block).

## `z.usp_SwapTableSync`

Source: [z.usp_SwapTableSync.sql](../modules/1070%20Procedures/z.usp_SwapTableSync.sql)

Iterates sequentially over active `'Prepared'` configs matching the selector (`@PublicationID`, `@PublicationName`, `@TableName`, or `@ConfigID`) and calls `z.usp_SyncOne`.

### Parameters

| Parameter | Type | Default | Description |
| --- | --- | --- | --- |
| `@PublicationID` | `int` | `null` | Target publication ID (primary campaign selector). |
| `@PublicationName` | `nvarchar(128)` | `null` | Target publication name. |
| `@TableName` | `nvarchar(max)` | `null` | Optional source table filter (one- or two-part name) or standalone selector when unique across active prepared swaps. |
| `@ConfigID` | `int` | `null` | Direct `z.SyncConfig.ConfigID` selector. |
| `@RaiseError` | `bit` | `0` | When `0`, errors are recorded in `z.SyncProgress` by `z.usp_SyncOne` and remaining tables continue. When `1`, rethrows on the first error. |

### Behavior

- Rejects active caller transactions (`@@trancount > 0`), matching `z.usp_SyncOne`.
- Busy configs held by another Sync session are skipped cleanly via `z.usp_SyncOne`'s non-blocking `@LockTimeout = 0` semaphore.
- If the publication or config exists but has no remaining active `'Prepared'` configs, returns cleanly without error.
- Keeping Change Tracking retention from expiring (and avoiding disabling Change Tracking or truncating source tables during an active swap) is the caller's responsibility; `z.usp_SwapTableSync` delegates directly to `z.usp_SyncOne` (whose `ChangeTracking` filter clamps an expired watermark upward). Configure adequate Change Tracking retention and set `@InitDeltaIntervalInSecond > 0` in `z.usp_SwapTablePrepare` for long initial loads.

## `z.usp_SwapTableCutover`

Source: [z.usp_SwapTableCutover.sql](../modules/1070%20Procedures/z.usp_SwapTableCutover.sql)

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
2. When `@ShowPlan = 0`, acquires transaction-scoped `z.Sync:<ConfigID>` semaphores (`@LockTimeout = -1`) in deterministic `ConfigID` order, re-validates settled `z.SyncProgress` state, runs up to `@FinalSyncIterations` online drain delta passes via `z.usp_SyncEvaluateFilter` + `z.usp_SyncCopy`, acquires the shared `z.usp_SwapTable` applock (`@LockTimeout = 0`) and deterministic `object_id`-ordered `TABLOCKX, HOLDLOCK` across all sources, replacements, and external FK tables, and executes one final guaranteed delta pass under those locks.
3. Copies object/column permissions and explicit ownership onto each replacement via `z.usp_CopyObjectPermission (@ReplaceExisting = 1)`, swaps via `z.usp_SwapTable` (1 table) or `z.usp_SwapTables` (multi-table batch), drops temporary `_Interface` view(s) and their triggers, disables `z.SyncConfig` (`IsActive = 0`), updates `z.SyncProgress` (`Param5 = N'Swapped'`, `Param6`), and sets `@BackupTables`.
4. Tables referenced by `WITH SCHEMABINDING` indexed views must have those indexed views dropped beforehand and recreated afterward inside the same caller transaction around `z.usp_SwapTableCutover`.

## `z.usp_SwapTableCleanup`

Source: [z.usp_SwapTableCleanup.sql](../modules/1070%20Procedures/z.usp_SwapTableCleanup.sql)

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
- Acquires transaction-scoped `z.Sync:<ConfigID>` semaphores (`@LockTimeout = -1`) in deterministic `ConfigID` order before dropping `_Interface` views/triggers, unswapped shadow tables (`Param5 = 'Prepared'`), and eligible retained backup tables (`Param5 = 'Swapped'` and `@DropBackupTable = 1`).
- Disables targeted `z.SyncConfig` rows (`IsActive = 0`, setting `Param5 = N'Cancelled'` on unswapped configs) and disables `z.SyncPublication` (`IsActive = 0`) when targeting the whole publication or when no active configs remain.
- Retains all `z.SyncPublication`, `z.SyncConfig`, `z.SyncProgress`, and `z.SyncHistory` rows and never disables database or table Change Tracking or CDC.
- Because the `_Interface` view name is derived solely from the replacement table name (`<Replacement>_Interface`), avoid reusing an explicit `@Replacement` table name across campaigns if you may repeat `z.usp_SwapTableCleanup` on an older campaign (prefer auto-generated `@Replacement` names or distinct explicit names per campaign).

## `z.usp_SwapTable`

Source: [z.usp_SwapTable.sql](../modules/1070%20Procedures/z.usp_SwapTable.sql)

### Quick Start

```sql
-- 1. Create and populate A_tmp (for example via z.usp_CopyTableSchema)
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

-- 3. Preview the swap plan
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

### Parameters

| Parameter | Type | Default | Description |
| --- | --- | --- | --- |
| `@TableName` | `nvarchar(max)` | *(required)* | Existing table (`A`) to replace in the target database (one- or two-part name). |
| `@Replacement` | `nvarchar(max)` | *(required)* | Pre-populated replacement table (`A_tmp`) in the same schema of the target database with the intended columns and indexes (one- or two-part name; no inbound foreign keys, triggers, or schemabound objects referencing it). Any staging defaults, check constraints, or outbound foreign keys on `@Replacement` are cleared during the swap; permissions and ownership already on `@Replacement` are preserved across `sp_rename`. |
| `@BackupTableName` | `nvarchar(128)` `output` | `null` | Unqualified name (unquoted or single-part bracketed) for the renamed original table (`A_tmp1`). When `null` or blank, defaults to `<SourceTable>_Old_<yyyyMMddHHmmss>_<ffffff>` (UTC, truncating `<SourceTable>` to fit 128 characters) and returns the resolved name. Qualified names or names longer than 128 characters are rejected. |
| `@DropBackupTable` | `bit` | `0` | When `0`, retains the renamed original table with renamed schema-scoped constraints and drops its DML triggers. When `1`, drops the backup table inside the transaction after removing its foreign keys. |
| `@WithCheck` | `bit` | `1` | When `1`, recreates originally trusted enabled foreign keys and check constraints with `WITH CHECK` inside the transaction. When `0`, recreates them with `WITH NOCHECK`. |
| `@ShowPlan` | `bit` | `0` | When `0`, executes the swap and emits zero result sets. When `1`, returns the ordered statement plan (`Ordinal`, `PartName`, `Definition`) targeting `@DatabaseName` (or the current database) and populates `@BackupTableName` without making any changes. |
| `@DatabaseName` | `nvarchar(max)` | `null` | Target database on the same SQL Server instance containing both `@TableName` and `@Replacement` (unquoted or bracketed, including 128-character bracketed names; bracketed names resolve by unquoted name first). Only `null` defaults to the current database; empty or whitespace strings are treated as database names and fail validation. |

### Behavior

1. Requires an active caller-initiated transaction (`@@trancount > 0`) when `@ShowPlan = 0`. Runs with `SET NOCOUNT ON` and inherits the caller's `XACT_ABORT` setting. Wraps DDL execution in `TRY...CATCH` with an internal `SAVE TRANSACTION` (`z_usp_SwapTable`), rolling back to the savepoint when the transaction remains committable (`xact_state() = 1`) and rethrowing the original error. Under caller `XACT_ABORT ON`, or when SQL Server marks the transaction uncommittable (`xact_state() = -1`, such as a `WITH CHECK` constraint validation error `547`), the caller must roll back the full outer transaction; callers own `begin tran`, `commit`, and outer `rollback`.
2. Resolves `@DatabaseName` (defaulting to the current database only when `null`), validates that it identifies an existing online accessible database, acquires an exclusive transaction-scoped application lock (`z.usp_SwapTable`, `@LockTimeout = 0`) in the target database when `@ShowPlan = 0` so concurrent swaps cannot run against the same database, and validates both table parameters and the target backup table name in that database. Rejects source tables that have encrypted (`WITH ENCRYPTION`) or non-T-SQL (CLR) DML triggers before making any changes.
3. Within the caller's active transaction in the target database:
   - Locks `@TableName`, `@Replacement`, external inbound child tables, and external outbound parent tables in deterministic `object_id` order.
   - Captures identity state (`last_value` and `IDENT_CURRENT`) before modifying the source table, rejecting swaps that would require reseeding an unpopulated replacement past an exhausted source identity.
   - Renames `@TableName` to `@BackupTableName`, drops all outbound, self-referencing, and inbound foreign keys (along with any pre-existing outbound foreign keys on `@Replacement`), and either drops `@BackupTableName` (`@DropBackupTable = 1`) or renames its schema-scoped constraints (`PK`, `UQ`, `DF`, `CK`) and drops its DML triggers (`@DropBackupTable = 0`).
   - Drops any existing default and check constraints on `@Replacement`, and renames `@Replacement` to `@TableName`.
   - Renames matched primary keys, unique constraints, and non-constraint indexes (matching `INCLUDE` columns order-independently; unmatched extra indexes on the target keep their names) to the original table's exact names, and recreates all source default constraints with their original names and expressions.
   - Recreates check constraints and outbound/self/inbound foreign keys (preserving trusted, untrusted, and disabled states), recreates DML triggers (preserving `ANSI_NULLS`, `QUOTED_IDENTIFIER`, `EXECUTE AS` principals, target binding, disabled state, and `First`/`Last` order), and maintains identity seed continuity (`DBCC CHECKIDENT`).

## `z.usp_SwapTables`

Source: [z.usp_SwapTables.sql](../modules/1070%20Procedures/z.usp_SwapTables.sql)

Use `z.usp_SwapTables` when swapping multiple related tables together in one database—such as tables linked by shared or circular foreign keys, or tables referenced by indexed views that the caller drops before swapping and recreates afterward inside the same transaction. Every foreign key involving any table in the batch is dropped once and recreated once against the final swapped table set, avoiding duplicate `WITH CHECK` scans and transient parent/child validation failures.

### Quick Start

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

### Parameters

| Parameter | Type | Default | Description |
| --- | --- | --- | --- |
| `@Tables` | `nvarchar(max)` | *(required)* | Non-empty JSON array of swap objects: `{"TableName": "<schema.table>", "Replacement": "<schema.table>", "BackupTableName": "<optional unqualified name>"}`. Sources and replacements must be strictly disjoint existing user tables (one- or two-part names) in the target database, with each `TableName` and `Replacement` pair in the same schema. Each replacement table should have the intended columns and indexes and no inbound foreign keys, triggers, or schemabound objects referencing it. |
| `@BackupTables` | `nvarchar(max)` `output` | `null` | Returns a JSON array (`TableName`, `Replacement`, `BackupTableName`) containing the resolved unqualified backup table name for each entry. When `BackupTableName` is omitted, `null`, or blank, defaults to `<SourceTable>_Old_<yyyyMMddHHmmss>_<ffffff>` (truncating `<SourceTable>` to fit 128 characters) using one shared UTC timestamp across the batch. Unquoted or single-part bracketed names are accepted; qualified names or names longer than 128 characters are rejected. |
| `@DropBackupTable` | `bit` | `0` | When `0`, retains all renamed original tables with renamed schema-scoped constraints and drops their DML triggers. When `1`, drops all backup tables inside the transaction after removing foreign keys. |
| `@WithCheck` | `bit` | `1` | When `1`, recreates originally trusted enabled foreign keys and check constraints with `WITH CHECK` once against the final swapped tables. When `0`, recreates them with `WITH NOCHECK`. |
| `@ShowPlan` | `bit` | `0` | When `0`, executes the swap and emits zero result sets. When `1`, returns the ordered multi-table statement plan (`Ordinal`, `PartName`, `Definition`) targeting `@DatabaseName` (or the current database) and populates `@BackupTables` without making any changes. |
| `@DatabaseName` | `nvarchar(max)` | `null` | Target database on the same SQL Server instance containing all tables in `@Tables` (unquoted or bracketed; identical resolution rules to `z.usp_SwapTable`). |

### Behavior

1. Requires an active caller-initiated transaction (`@@trancount > 0`) when `@ShowPlan = 0`. Runs with `SET NOCOUNT ON`, inherits the caller's `XACT_ABORT`, and uses an internal `SAVE TRANSACTION` (`z_usp_SwapTables`) to roll back partial DDL when `xact_state() = 1` (outer transaction rollback remains the caller's responsibility when `xact_state() = -1`).
2. Acquires the same per-database exclusive transaction-scoped application lock (`z.usp_SwapTable`, `@LockTimeout = 0`) in the target database when `@ShowPlan = 0`, preventing concurrent `z.usp_SwapTable` and `z.usp_SwapTables` executions against the same database.
3. Validates that all `TableName` and `Replacement` entries resolve to distinct, disjoint user tables, that no resolved backup table name already exists or collides within the batch, and that no source table has encrypted (`WITH ENCRYPTION`) or non-T-SQL (CLR) DML triggers.
4. Executes globally in phases across all tables in the batch:
   - Locks all sources, replacements, external inbound child tables, and external outbound parent tables in deterministic `object_id` order.
   - Renames all source tables to their backup names, drops all deduplicated foreign keys (self, internal, outbound, and inbound) once along with any pre-existing outbound foreign keys on replacements, and either drops backup tables (`@DropBackupTable = 1`) or renames their schema-scoped constraints and drops their DML triggers (`@DropBackupTable = 0`).
   - Drops existing replacement defaults and check constraints and renames replacements into place.
   - Performs batch-wide two-phase index/PK/UQ renaming (matching `INCLUDE` columns order-independently), recreates defaults and check constraints, recreates all deduplicated foreign keys once against the final swapped table set, recreates DML triggers (preserving `EXECUTE AS` principals and verifying target binding), and restores identity seed continuity.

## Prerequisites & Limitations

- Requires SQL Server 2019 (15.x) or later.
- **Permissions and ownership**: Callers need `ALTER` on the schemas, swapped tables, and any external child tables with inbound foreign keys, plus `CONTROL` / `TAKE OWNERSHIP` (or `db_owner`) when recreating `EXECUTE AS` triggers or reseeding identities with `DBCC CHECKIDENT`. Neither swap procedure modifies table permissions or explicit ownership; call [`z.usp_CopyObjectPermission`](../../010-Security/docs/reference/z.usp_CopyObjectPermission.md) (`@ReplaceExisting = 1`) before swapping (either before or inside the swap transaction) so replacement tables carry the intended permissions and ownership across `sp_rename`—including before recreating `EXECUTE AS SELF` or ownership-chained triggers.
- **Session settings**: Assumes standard SQL Server session defaults (`SET ROWCOUNT 0`, `SET ANSI_NULL_DFLT_ON ON`).
- **Collation**: Assumes the database hosting `z.usp_SwapTable` and `z.usp_SwapTables` shares the server and `tempdb` collation. `@DatabaseName` may target a database with a different collation (including case-sensitive databases).
- **Same schema only**: Cross-schema swaps are not supported; each source table and its replacement table must be in the same schema.
- **Indexes**: Matched primary keys, unique constraints, and non-constraint indexes on the replacement table are renamed to the source table's exact names. Unmatched extra indexes on the replacement keep their names; if an unmatched extra index already uses the exact name of a matched source index, SQL Server raises native Error `15335` and the swap rolls back cleanly. Indexes present only on the source table are not recreated automatically.
- **Extended properties**: Extended properties are not copied from the source table.
- **Rename-restricted tables**: Tables that SQL Server forbids renaming with `sp_rename` (such as tables referenced by `WITH SCHEMABINDING` indexed views or functions, CDC-enabled tables, replication articles, or temporal tables) fail natively when `sp_rename` executes; drop and recreate indexed views around `z.usp_SwapTables` within the same caller transaction.
- **Triggers**: Source tables with encrypted (`WITH ENCRYPTION`) or non-T-SQL (CLR) DML triggers are rejected before modifying any objects because their definitions cannot be scripted and recreated. DML triggers in non-default schemas must schema-qualify both trigger and target table names in their `CREATE TRIGGER` definition, and triggers previously renamed with `sp_rename` retain their original name inside `sys.sql_modules.definition`; both procedures verify trigger binding after recreation and roll back if a recreated trigger does not bind to the swapped table or cannot preserve its `EXECUTE AS` principal.
- **Concurrency**: Concurrent `z.usp_SwapTable` and `z.usp_SwapTables` executions targeting the same database are mutually excluded via the shared transaction-scoped exclusive application lock (`z.usp_SwapTable`); sequential swaps within the same transaction and concurrent swaps targeting different databases are supported.
- **Transactions**: Distributed (cross-server / MSDTC) transactions are not supported because execution uses `SAVE TRANSACTION` (single-server local and cross-database transactions are supported).
