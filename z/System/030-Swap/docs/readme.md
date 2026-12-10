# Swap

[System documentation](../../docs/readme.md)

Swap provides `z.usp_SwapTable` (single table) and `z.usp_SwapTables` (multi-table batch), standalone atomic table-swap procedures that replace existing tables with pre-populated replacement tables in a single caller-managed transaction while preserving constraint, index, foreign-key, trigger, and identity definitions under the original tables' names. Copy object permissions and explicit ownership onto replacement tables beforehand with [`z.usp_CopyObjectPermission`](../../010-Security/docs/reference/z.usp_CopyObjectPermission.md).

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
