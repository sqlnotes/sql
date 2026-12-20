# z.usp_SwapTables

[CopyMoveSwap](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_SwapTables.sql)

## Purpose and behavior

Atomically swaps multiple source user tables with pre-populated replacement tables in one database within a caller-initiated transaction. Every foreign key involving any table in the batch (self-referencing, internal between batch members, outbound, or inbound) is deduplicated, dropped once, and recreated once against the final swapped table set—avoiding duplicate `WITH CHECK` scans and transient parent/child validation failures, and supporting circular foreign keys or caller-managed indexed views dropped and recreated in the same transaction.

Execution flow:

1. Parses and validates `@Tables` as a non-empty JSON array of objects, resolves `@DatabaseName`, and when `@ShowPlan = 0`, acquires the shared per-database exclusive transaction-scoped application lock (`z.usp_SwapTable`, `@LockTimeout = 0`) in the target database.
2. Validates that all `TableName` and `Replacement` entries resolve to distinct, disjoint user tables in matching schemas, that no resolved backup table name already exists or collides within the batch, and that no source table has encrypted (`WITH ENCRYPTION`) or non-T-SQL (CLR) DML triggers.
3. Executes globally in phases across all tables in the batch:
   - Locks all sources, replacements, external inbound child tables, and external outbound parent tables in deterministic `object_id` order (`TABLOCKX, HOLDLOCK`).
   - Captures identity state for all pairs and validates against reseeding past exhausted source identities.
   - Renames all source tables to their backup names, drops all deduplicated foreign keys once along with any pre-existing outbound foreign keys on replacements, and either drops backup tables (`@DropBackupTable = 1`) or renames their schema-scoped constraints and drops their DML triggers (`@DropBackupTable = 0`).
   - Drops existing replacement defaults and check constraints and renames replacements into place.
   - Performs batch-wide two-phase index/PK/UQ renaming (matching `INCLUDE` columns order-independently), recreates defaults and check constraints, recreates all deduplicated foreign keys once against the final swapped table set, recreates DML triggers (preserving `EXECUTE AS` principals and verifying target binding), and restores identity seed continuity.

## Parameters and defaults

```text
@Tables nvarchar(max)
@BackupTables nvarchar(max) = null output
@DropBackupTable bit = 0
@WithCheck bit = 1
@ShowPlan bit = 0
@DatabaseName nvarchar(max) = null
```

- `@Tables`: Required. Non-empty JSON array of swap objects: `{"TableName": "<schema.table>", "Replacement": "<schema.table>", "BackupTableName": "<optional unqualified name>"}`. Sources and replacements must be strictly disjoint existing user tables (one- or two-part names) in the target database, with each `TableName` and `Replacement` pair in the same schema.
- `@BackupTables`: Optional `OUTPUT`. Returns a JSON array (`TableName`, `Replacement`, `BackupTableName`) containing the resolved unqualified backup table name for each entry. When `BackupTableName` is omitted, `null`, or blank, defaults to `<SourceTable>_Old_<yyyyMMddHHmmss>_<ffffff>` (truncating `<SourceTable>` to fit 128 characters) using one shared UTC timestamp across the batch. Unquoted or single-part bracketed names are accepted; qualified names or names longer than 128 characters are rejected.
- `@DropBackupTable`: When `0` (default), retains all renamed original tables with renamed schema-scoped constraints and drops their DML triggers. When `1`, drops all backup tables inside the transaction after removing foreign keys.
- `@WithCheck`: When `1` (default), recreates originally trusted enabled foreign keys and check constraints with `WITH CHECK` once against the final swapped tables. When `0`, recreates them with `WITH NOCHECK`.
- `@ShowPlan`: When `0` (default), executes the batch swap and emits zero result sets. When `1`, returns the ordered multi-table statement plan (`Ordinal`, `PartName`, `Definition`) targeting `@DatabaseName` (or the current database) and populates `@BackupTables` without making any changes.
- `@DatabaseName`: Target database on the same SQL Server instance containing all tables in `@Tables` (unquoted or bracketed; identical resolution rules to [z.usp_SwapTable](z.usp_SwapTable.md)).

## Results and side effects

- When `@ShowPlan = 0`: returns no result set, populates `@BackupTables`, and swaps all tables atomically inside the caller's transaction.
- When `@ShowPlan = 1`: returns one result set (`Ordinal`, `PartName`, `Definition`) and populates `@BackupTables` without acquiring locks or modifying objects.
- Throws error `50000` when called outside a transaction (`@ShowPlan = 0` and `@@trancount = 0`), when `@Tables` JSON or table/backup entries fail validation, when another swap holds the `z.usp_SwapTable` applock, or when any source table has encrypted/CLR triggers or incompatible identity state.

## Transactions, permissions, and limits

- **Transaction ownership**: Requires an active caller-initiated transaction (`@@trancount > 0`) when `@ShowPlan = 0`. Sets `NOCOUNT ON`, inherits the caller's `XACT_ABORT`, and uses an internal `SAVE TRANSACTION` (`z_usp_SwapTables`) to roll back partial DDL when `xact_state() = 1` (outer rollback remains the caller's responsibility when `xact_state() = -1`). Distributed (MSDTC) transactions are not supported.
- **Concurrency**: Shares the per-database transaction-scoped exclusive application lock `z.usp_SwapTable` (`@LockTimeout = 0`) with `z.usp_SwapTable`.
- **Permissions and ownership**: Same as [z.usp_SwapTable](z.usp_SwapTable.md). Call [`z.usp_CopyObjectPermission`](../../../010-Security/docs/reference/z.usp_CopyObjectPermission.md) (`@ReplaceExisting = 1`) on every replacement table before swapping.
- **Limits**: Same schema, session-default, collation, index-name collision (Error `15335`), extended-property, rename-restriction, and trigger limitations as [z.usp_SwapTable](z.usp_SwapTable.md). Drop and recreate `WITH SCHEMABINDING` indexed views around `z.usp_SwapTables` within the same caller transaction.

## Example

```sql
declare @Tables nvarchar(max) = N'[
	{"TableName": "dbo.Customers", "Replacement": "dbo.Customers_tmp"},
	{"TableName": "dbo.Orders",    "Replacement": "dbo.Orders_tmp", "BackupTableName": "Orders_Old"}
]';
declare @BackupTables nvarchar(max);

begin try
	begin tran;
	exec z.usp_SwapTables
		@Tables = @Tables,
		@BackupTables = @BackupTables output,
		@DropBackupTable = 0;
	commit;
end try
begin catch
	if @@trancount > 0 rollback;
	throw;
end catch;

select @BackupTables BackupTables;
```

## Dependencies

`z.fn_ResolveDatabaseName`.
