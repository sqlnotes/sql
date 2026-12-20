# z.usp_RenamePartition

[Partition](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_RenamePartition.sql)

## Purpose and behavior

Atomically renames a partition function and/or its single partition scheme inside a caller-initiated transaction using metadata-only partition switching (`ALTER TABLE ... SWITCH`). Supports zero or more partition-aligned tables on that scheme while preserving filegroup mappings (including `NEXT USED` filegroups), per-partition compression, indexes, defaults, CHECK constraints, foreign keys (self, internal, outbound, and inbound), explicit table ownership, object and column permissions, DML triggers, and identity continuity.

Execution paths:

- **No-op**: When resolved source and target names already match exactly (binary `Latin1_General_100_BIN2` comparison), returns cleanly without modifying objects (or returns an empty plan when `@ShowPlan = 1`).
- **1-hop execution**: Used when neither target name collides with a source name under the target database's collation (for example, renaming both function and scheme to new names, or renaming only the scheme to a new name). Creates the new partition object(s), drops deduplicated foreign keys once, creates empty staging tables on the new scheme with exact columns and per-partition compression, switches all partitions `1..fanout`, drops the empty source tables, renames staging tables and PK/UQ constraints back to their original names, and drops the old scheme/function.
- **2-hop execution**: Used when keeping the scheme name while renaming the function, or performing a case-only rename in a case-insensitive database. Switches tables onto a temporary partition scheme (and temporary function when needed), drops the empty source tables and old partition object(s), creates the final partition object(s) and final tables directly under their original names and constraint/index names, switches all partitions back, and drops the temporary objects.
- **Metadata restoration**: Restores defaults, CHECK constraints, deduplicated foreign keys, explicit ownership and object/column permissions, DML triggers (preserving `ANSI_NULLS`, `QUOTED_IDENTIFIER`, `EXECUTE AS` principals, target binding, disabled state, and `First`/`Last` order), and identity continuity (`DBCC CHECKIDENT`) once after all switches complete.

## Parameters and defaults

```text
@PartitionFunctionName nvarchar(max) = null
@NewPartitionFunctionName nvarchar(max) = null
@PartitionSchemeName nvarchar(max) = null
@NewPartitionSchemeName nvarchar(max) = null
@WithCheck bit = 1
@ShowPlan bit = 0
@DatabaseName nvarchar(max) = null
```

- `@PartitionFunctionName`: Existing partition function name (unquoted or single-part bracketed, max 128 characters). May be omitted when `@PartitionSchemeName` is supplied.
- `@NewPartitionFunctionName`: Desired partition function name (unquoted or single-part bracketed). Omit or pass unchanged to keep the existing function name.
- `@PartitionSchemeName`: Existing partition scheme name (unquoted or single-part bracketed). May be omitted when `@PartitionFunctionName` is supplied (auto-resolved when the function has a single scheme).
- `@NewPartitionSchemeName`: Desired partition scheme name (unquoted or single-part bracketed). Omit or pass unchanged to keep the existing scheme name.
- `@WithCheck`: When `1` (default), recreates originally trusted enabled CHECK constraints and foreign keys with `WITH CHECK`. When `0`, recreates them with `WITH NOCHECK`.
- `@ShowPlan`: `0` (default) executes the rename; `1` returns the ordered statement plan without modifying objects and without requiring an active transaction.
- `@DatabaseName`: Target database on the same SQL Server instance (unquoted or bracketed; bracketed names resolve by unquoted name first). `NULL` defaults to the current database.

At least one source (`@PartitionFunctionName` or `@PartitionSchemeName`) and at least one target (`@NewPartitionFunctionName` or `@NewPartitionSchemeName`) must be provided.

## Results and side effects

- **When `@ShowPlan = 1`**: Returns `(Ordinal int, PartName varchar(40), Definition nvarchar(max))` ordered by `Ordinal` targeting `@DatabaseName`. Modifies no objects and acquires no application lock.
- **When `@ShowPlan = 0`**: Returns no result set. Atomically renames the partition function and/or partition scheme and migrates all aligned tables on the scheme inside the caller's transaction. Does not update `z.PartitionedTableDataRetention` or any other metadata table—update retention policies separately if the renamed partition function has a configured policy.
- **Errors (`50000`)**: Raised when called outside a transaction with `@ShowPlan = 0`, invalid or missing source/target names, inaccessible `@DatabaseName`, another rename is active in `@DatabaseName`, partition function/scheme does not exist or mismatch, function has more than one scheme, target name already exists on another object, unsupported key/table/index/column/trigger features, or DDL failure (rolling back to savepoint `z_usp_RenamePartition` when `xact_state() = 1` before rethrowing).

## Transactions, permissions, and limits

- **Caller-managed transaction and savepoint**: When `@ShowPlan = 0`, requires an active caller-initiated transaction (`@@trancount > 0`). Runs with `SET NOCOUNT ON`, inherits the caller's `XACT_ABORT` setting, acquires an exclusive transaction-scoped application lock (`z.usp_RenamePartition`, `@LockTimeout = 0`) in `@DatabaseName`, locks all affected tables and external FK-related tables in deterministic `object_id` order, and wraps DDL execution in `SAVE TRANSACTION z_usp_RenamePartition`. Distributed (MSDTC) transactions are not supported because of `SAVE TRANSACTION`.
- **SQL Server version**: Requires SQL Server 2019 (15.x) or later.
- **1:1 function-to-scheme limit**: Partition functions referenced by more than one partition scheme are rejected. Functions with zero schemes are supported when renaming the function alone; schemes with zero tables are supported.
- **Partition-aligned tables only**: Every index on every table using the scheme must be enabled, partition-aligned on the same scheme and column, and of a supported type (rowstore or columnstore). Standalone partitioned nonclustered indexes on tables whose base does not use the scheme, and partitioned non-table objects (such as partitioned indexed views), are rejected.
- **Unsupported features**: Memory-optimized, temporal, FileTable, graph, FILESTREAM, CDC, Change Tracking, replicated, and full-text tables; XML, spatial, disabled, hypothetical, and ordered/data-clustered columnstore indexes; XML compression; sparse, column-set, generated, hidden, encrypted, masked, rule-bound, legacy `ANSI_PADDING OFF`, and standalone bound-default columns; and encrypted or CLR DML triggers.
- **Schema-bound references**: Tables referenced by `WITH SCHEMABINDING` objects (indexed views, schema-bound functions) cannot be switched; drop and recreate those objects around `z.usp_RenamePartition` inside the same caller transaction.
- **Statistics and extended properties**: `ALTER TABLE ... SWITCH` does not transfer table or index statistics histograms to newly created tables, and extended properties are not copied.
- **Permissions**: Requires `db_owner` or equivalent DDL, `CONTROL`/`ALTER` on affected tables, schemas, external FK tables, partition functions, and partition schemes, plus `IMPERSONATE` when preserving `EXECUTE AS` trigger principals.

## Example

```sql
-- 1. Preview renaming both partition function and partition scheme (1-hop)
exec z.usp_RenamePartition
	@PartitionFunctionName = N'PF_Orders',
	@NewPartitionFunctionName = N'PF_OrdersArchive',
	@PartitionSchemeName = N'PS_Orders',
	@NewPartitionSchemeName = N'PS_OrdersArchive',
	@ShowPlan = 1;

-- 2. Execute inside a caller-managed transaction
begin try
	begin tran;
	exec z.usp_RenamePartition
		@PartitionFunctionName = N'PF_Orders',
		@NewPartitionFunctionName = N'PF_OrdersArchive',
		@PartitionSchemeName = N'PS_Orders',
		@NewPartitionSchemeName = N'PS_OrdersArchive';
	commit;
end try
begin catch
	if @@trancount > 0 rollback;
	throw;
end catch;
```

## Dependencies

`z.fn_ResolveDatabaseName`, `sys.sp_executesql`, `sys.sp_getapplock`, `sys.sp_rename`, `sys.sp_settriggerorder`, `sys.partition_functions`, `sys.partition_schemes`, `sys.partition_parameters`, `sys.partition_range_values`, `sys.destination_data_spaces`, `sys.filegroups`, `sys.tables`, `sys.indexes`, `sys.index_columns`, `sys.partitions`, `sys.columns`, `sys.types`, `sys.check_constraints`, `sys.default_constraints`, `sys.foreign_keys`, `sys.foreign_key_columns`, `sys.database_permissions`, `sys.database_principals`, `sys.triggers`, `sys.sql_modules`.
