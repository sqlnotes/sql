# z.usp_SwapTable

[CopyMoveSwap](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_SwapTable.sql)

## Purpose and behavior

Atomically swaps a single source user table with a pre-populated replacement table in the same schema within a caller-initiated transaction, preserving constraints, indexes, foreign keys, DML triggers, and identity continuity under the original table's names.

Execution flow:

1. Resolves `@DatabaseName` (defaulting to the current database only when `null`), validates that it identifies an existing online accessible database, and when `@ShowPlan = 0`, acquires an exclusive transaction-scoped application lock (`z.usp_SwapTable`, `@LockTimeout = 0`) in the target database so concurrent swaps cannot run against the same database.
2. Validates `@TableName`, `@Replacement`, and `@BackupTableName` in the target database, rejecting source tables with encrypted (`WITH ENCRYPTION`) or non-T-SQL (CLR) DML triggers before making any changes.
3. Locks `@TableName`, `@Replacement`, external inbound child tables, and external outbound parent tables in deterministic `object_id` order (`TABLOCKX, HOLDLOCK`).
4. Captures identity state (`last_value` and `IDENT_CURRENT`) before modifying the source table, rejecting swaps that would require reseeding an unpopulated replacement past an exhausted source identity.
5. Renames `@TableName` to `@BackupTableName`, drops all outbound, self-referencing, and inbound foreign keys (along with any pre-existing outbound foreign keys on `@Replacement`), and either drops `@BackupTableName` (`@DropBackupTable = 1`) or renames its schema-scoped constraints (`PK`, `UQ`, `DF`, `CK`) and drops its DML triggers (`@DropBackupTable = 0`).
6. Drops any existing default and check constraints on `@Replacement`, and renames `@Replacement` to `@TableName`.
7. Renames matched primary keys, unique constraints, and non-constraint indexes (matching `INCLUDE` columns order-independently; unmatched extra indexes on the replacement keep their names) to the original table's exact names, and recreates all source default constraints with their original names and expressions.
8. Recreates check constraints and outbound/self/inbound foreign keys (preserving trusted, untrusted, and disabled states), recreates DML triggers (preserving `ANSI_NULLS`, `QUOTED_IDENTIFIER`, `EXECUTE AS` principals, target binding, disabled state, and `First`/`Last` order), and restores identity seed continuity (`DBCC CHECKIDENT`).

## Parameters and defaults

```text
@TableName nvarchar(max)
@Replacement nvarchar(max)
@BackupTableName nvarchar(128) = null output
@DropBackupTable bit = 0
@WithCheck bit = 1
@ShowPlan bit = 0
@DatabaseName nvarchar(max) = null
```

- `@TableName`: Required. Existing table (`A`) to replace in the target database (one- or two-part name).
- `@Replacement`: Required. Pre-populated replacement table (`A_tmp`) in the same schema of the target database with the intended columns and indexes (one- or two-part name; no inbound foreign keys, triggers, or schemabound objects referencing it). Any staging defaults, check constraints, or outbound foreign keys on `@Replacement` are cleared during the swap; permissions and ownership already on `@Replacement` are preserved across `sp_rename`.
- `@BackupTableName`: Optional `OUTPUT`. Unqualified name (unquoted or single-part bracketed) for the renamed original table. When `null` or blank, defaults to `<SourceTable>_Old_<yyyyMMddHHmmss>_<ffffff>` (UTC, truncating `<SourceTable>` to fit 128 characters) and returns the resolved name. Qualified names or names longer than 128 characters are rejected.
- `@DropBackupTable`: When `0` (default), retains the renamed original table with renamed schema-scoped constraints and drops its DML triggers. When `1`, drops the backup table inside the transaction after removing its foreign keys.
- `@WithCheck`: When `1` (default), recreates originally trusted enabled foreign keys and check constraints with `WITH CHECK` inside the transaction. When `0`, recreates them with `WITH NOCHECK`.
- `@ShowPlan`: When `0` (default), executes the swap and emits zero result sets. When `1`, returns the ordered statement plan (`Ordinal`, `PartName`, `Definition`) targeting `@DatabaseName` (or the current database) and populates `@BackupTableName` without making any changes.
- `@DatabaseName`: Target database on the same SQL Server instance containing both `@TableName` and `@Replacement` (unquoted or bracketed, including 128-character bracketed names; bracketed names resolve by unquoted name first). Only `null` defaults to the current database; empty or whitespace strings fail validation.

## Results and side effects

- When `@ShowPlan = 0`: returns no result set, populates `@BackupTableName`, and swaps the tables inside the caller's transaction.
- When `@ShowPlan = 1`: returns one result set (`Ordinal`, `PartName`, `Definition`) and populates `@BackupTableName` without acquiring locks or modifying objects.
- Throws error `50000` when called outside a transaction (`@ShowPlan = 0` and `@@trancount = 0`), when `@DatabaseName`, `@TableName`, `@Replacement`, or `@BackupTableName` fail validation, when another swap holds the `z.usp_SwapTable` applock in the target database, or when source has encrypted/CLR triggers or incompatible identity state.

## Transactions, permissions, and limits

- **Transaction ownership**: Requires an active caller-initiated transaction (`@@trancount > 0`) when `@ShowPlan = 0`. Sets `NOCOUNT ON` and inherits the caller's `XACT_ABORT` setting. Uses an internal `SAVE TRANSACTION` (`z_usp_SwapTable`), rolling back to the savepoint when `xact_state() = 1` and rethrowing. Under caller `XACT_ABORT ON`, or when SQL Server marks the transaction uncommittable (`xact_state() = -1`, such as a `WITH CHECK` error `547`), the caller must roll back the outer transaction. Distributed (MSDTC) transactions are not supported.
- **Concurrency**: Mutually excluded with concurrent `z.usp_SwapTable` and `z.usp_SwapTables` calls targeting the same database via the shared transaction-scoped exclusive applock `z.usp_SwapTable` (`@LockTimeout = 0`). Sequential swaps in the same transaction and concurrent swaps targeting different databases are supported.
- **Permissions and ownership**: Callers need `ALTER` on the schema, swapped tables, and external child tables with inbound foreign keys, plus `CONTROL` / `TAKE OWNERSHIP` (or `db_owner`) when recreating `EXECUTE AS` triggers or reseeding identities with `DBCC CHECKIDENT`. Does not modify table permissions or explicit ownership—call [`z.usp_CopyObjectPermission`](../../../010-Security/docs/reference/z.usp_CopyObjectPermission.md) (`@ReplaceExisting = 1`) before swapping.
- **Limits**:
  - Same schema only; cross-schema swaps are not supported.
  - Assumes standard session defaults (`SET ROWCOUNT 0`, `SET ANSI_NULL_DFLT_ON ON`) and that the host database shares the server and `tempdb` collation (`@DatabaseName` may use a different collation, including case-sensitive).
  - Unmatched extra indexes on `@Replacement` keep their names; if one already uses the exact name of a matched source index, SQL Server raises native Error `15335` and the swap rolls back. Indexes present only on `@TableName` are not recreated automatically.
  - Extended properties are not copied from `@TableName`.
  - Rename-restricted tables (referenced by `WITH SCHEMABINDING` views/functions, CDC-enabled, replication articles, temporal tables) fail natively on `sp_rename`.
  - DML triggers in non-default schemas must schema-qualify both trigger and target table names; triggers previously renamed with `sp_rename` retain their original name inside `sys.sql_modules.definition`. Target binding and `EXECUTE AS` preservation are verified after recreation.

## Example

```sql
declare @BackupName nvarchar(128);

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
```

## Dependencies

`z.fn_ResolveDatabaseName`.
