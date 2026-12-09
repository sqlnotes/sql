# Swap

[System documentation](../../docs/readme.md)

Swap provides `z.usp_SwapTable`, a standalone atomic table-swap procedure that replaces an existing table with a pre-populated target table in a single transaction while preserving all constraint, index, foreign-key, trigger, identity, and permission definitions under the original table's names.

## `z.usp_SwapTable`

### Parameters

| Parameter | Type | Default | Description |
| --- | --- | --- | --- |
| `@TableName` | `nvarchar(256)` | *(required)* | Existing table (`A`) to replace in the target database (one- or two-part name). |
| `@Replacement` | `nvarchar(256)` | *(required)* | Pre-populated replacement table (`A_tmp`) in the target database with matching columns/indexes and no dependent objects yet (one- or two-part name). |
| `@BackupTableName` | `nvarchar(128)` `output` | `null` | Unqualified name for the renamed original table (`A_tmp1`). When `null`, defaults to `<SourceTable>_Old_<yyyyMMddHHmmss>_<ffffff>` (UTC) and returns the resolved name. |
| `@DropBackupTable` | `bit` | `0` | When `0`, retains the renamed original table with renamed schema-scoped constraints and drops its DML triggers. When `1`, drops the backup table inside the transaction after removing its foreign keys. |
| `@WithCheck` | `bit` | `1` | When `1`, recreates originally trusted enabled foreign keys and check constraints with `WITH CHECK` inside the transaction. When `0`, recreates them with `WITH NOCHECK`. |
| `@ShowPlan` | `bit` | `0` | When `1`, returns the ordered statement plan (`Ordinal`, `PartName`, `Definition`) targeting `@DatabaseName` (or the current database) and sets `@BackupTableName` without making any changes. |
| `@DatabaseName` | `nvarchar(max)` | `null` | Target database on the same SQL Server instance containing both `@TableName` and `@Replacement` (unquoted or bracketed, including 128-character bracketed names; bracketed names resolve by unquoted name first). Only `null` defaults to the current database; empty or whitespace strings are treated as database names and fail validation. |

### Behavior

1. Requires an active caller-initiated transaction (`@@trancount > 0`) when `@ShowPlan = 0`. Runs with `SET NOCOUNT ON` and inherits the caller's `XACT_ABORT` setting. Wraps DDL execution in `TRY...CATCH` with an internal `SAVE TRANSACTION` (`z_usp_SwapTable`), rolling back to the savepoint when the transaction remains committable (`xact_state() = 1`) and rethrowing the original error. Under caller `XACT_ABORT ON`, or when SQL Server marks the transaction uncommittable (`xact_state() = -1`, such as a `WITH CHECK` constraint validation error `547`), the caller must roll back the full outer transaction; callers own `begin tran`, `commit`, and outer `rollback`.
2. Resolves `@DatabaseName` (defaulting to the current database only when `null`), validates that it identifies an existing online accessible database, acquires an exclusive transaction-scoped application lock (`z.usp_SwapTable`, `@LockTimeout = 0`) in the target database when `@ShowPlan = 0` so concurrent swaps cannot run against the same database, and validates both table parameters and the target backup table name in that database. Rejects source tables that have encrypted (`WITH ENCRYPTION`) or non-T-SQL (CLR) DML triggers before making any changes.
3. Within the caller's active transaction in the target database:
   - Locks `@TableName`, `@Replacement`, and any child tables with inbound foreign keys.
   - Captures identity `last_value` before modifying the source table.
   - Renames `@TableName` to `@BackupTableName`, drops all outbound, self-referencing, and inbound foreign keys, and either drops `@BackupTableName` (`@DropBackupTable = 1`) or renames its schema-scoped constraints (`PK`, `UQ`, `DF`, `CK`) and drops its DML triggers (`@DropBackupTable = 0`).
   - Drops any existing default constraints on `@Replacement`, transfers schema if `@Replacement` is in a different schema, and renames `@Replacement` to `@TableName`.
   - Renames matched primary keys, unique constraints, and non-constraint indexes to the original table's exact names (unmatched extra indexes on the target keep their names), and recreates all source default constraints with their original names and expressions.
   - Recreates check constraints and outbound/self/inbound foreign keys (preserving trusted, untrusted, and disabled states), DML triggers (preserving `ANSI_NULLS`, `QUOTED_IDENTIFIER`, disabled state, and `First`/`Last` order), identity seed continuity (`DBCC CHECKIDENT`), and table/column permissions (`GRANT`, `GRANT ... WITH GRANT OPTION`, `DENY`, and column-level `REVOKE`).

### Quick Start

```sql
-- 1. Create and populate A_tmp (for example via z.usp_CopyTableSchema)
exec z.usp_CopyTableSchema
	@FullSourceTableName = N'dbo.Orders',
	@FullTargetTableName = N'dbo.Orders_tmp',
	@DataCompression = 'PAGE';
-- ... copy data into dbo.Orders_tmp ...

-- 2. Preview the swap plan
declare @BackupName nvarchar(128);
exec z.usp_SwapTable
	@TableName = N'dbo.Orders',
	@Replacement = N'dbo.Orders_tmp',
	@BackupTableName = @BackupName output,
	@ShowPlan = 1;

-- 3. Execute atomic swap within a caller-managed transaction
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

-- 4. Swap tables in another database on the same SQL Server instance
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

## Prerequisites & Limitations

- Requires SQL Server 2019 (15.x) or later.
- Tables that SQL Server forbids renaming with `sp_rename` (such as tables referenced by `WITH SCHEMABINDING` views/functions, CDC-enabled tables, replication articles, or temporal tables) fail natively when `sp_rename` executes.
- Source tables with encrypted (`WITH ENCRYPTION`) or non-T-SQL (CLR) DML triggers are rejected before modifying any objects because their definitions cannot be scripted and recreated.
- DML triggers previously renamed with `sp_rename` retain their original name inside `sys.sql_modules.definition` (a SQL Server limitation); drop and recreate triggers instead of renaming them with `sp_rename`.
- Concurrent `z.usp_SwapTable` executions targeting the same database are rejected immediately via a transaction-scoped exclusive application lock (`z.usp_SwapTable`); sequential swaps within the same transaction and concurrent swaps targeting different databases are supported.
- Distributed (cross-server / MSDTC) transactions are not supported because execution uses `SAVE TRANSACTION` (single-server local and cross-database transactions are supported).
