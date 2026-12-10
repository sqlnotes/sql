# Partition rename

[Reference index](readme.md) · [Guide](../readme.md)

## `z.usp_RenamePartition`

Source: [z.usp_RenamePartition.sql](../../modules/1070%20Procedures/z.usp_RenamePartition.sql)

Atomically renames a partition function and/or its single partition scheme inside a caller-initiated transaction using metadata-only partition switching (`ALTER TABLE ... SWITCH`). Supports zero or more partition-aligned tables on that scheme while preserving filegroup mappings (including `NEXT USED` filegroups), per-partition compression, indexes, defaults, check constraints, foreign keys, explicit ownership, object/column permissions, DML triggers, and identity continuity.

### Quick Start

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

-- 3. Rename only the partition function while keeping the scheme name (2-hop)
begin try
	begin tran;
	exec z.usp_RenamePartition
		@PartitionFunctionName = N'PF_OrdersArchive',
		@NewPartitionFunctionName = N'PF_OrdersV2';
	commit;
end try
begin catch
	if @@trancount > 0 rollback;
	throw;
end catch;

-- 4. Rename only the partition scheme in another database (1-hop)
begin try
	begin tran;
	exec z.usp_RenamePartition
		@PartitionSchemeName = N'PS_OrdersArchive',
		@NewPartitionSchemeName = N'PS_OrdersV2',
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
| `@PartitionFunctionName` | `nvarchar(max)` | `null` | Existing partition function name (unquoted or single-part bracketed). May be omitted when `@PartitionSchemeName` is supplied. |
| `@NewPartitionFunctionName` | `nvarchar(max)` | `null` | Desired partition function name (unquoted or single-part bracketed). Omit or pass unchanged to keep the existing function name. |
| `@PartitionSchemeName` | `nvarchar(max)` | `null` | Existing partition scheme name (unquoted or single-part bracketed). May be omitted when `@PartitionFunctionName` is supplied (auto-resolved if the function has a single scheme). |
| `@NewPartitionSchemeName` | `nvarchar(max)` | `null` | Desired partition scheme name (unquoted or single-part bracketed). Omit or pass unchanged to keep the existing scheme name. |
| `@WithCheck` | `bit` | `1` | When `1`, recreates originally trusted enabled CHECK constraints and foreign keys with `WITH CHECK`. When `0`, recreates them with `WITH NOCHECK`. |
| `@ShowPlan` | `bit` | `0` | When `0`, executes the rename and emits zero result sets. When `1`, returns the ordered statement plan (`Ordinal`, `PartName`, `Definition`) targeting `@DatabaseName` without modifying any objects and without requiring an active transaction. |
| `@DatabaseName` | `nvarchar(max)` | `null` | Target database on the same SQL Server instance (unquoted or bracketed; bracketed names resolve by unquoted name first). Only `null` defaults to the current database. |

At least one source (`@PartitionFunctionName` or `@PartitionSchemeName`) and at least one target (`@NewPartitionFunctionName` or `@NewPartitionSchemeName`) must be provided. When resolved source and target names already match exactly (binary comparison), the procedure succeeds as a no-op.

### Behavior

1. **Transaction and locking**: Requires an active caller-initiated transaction (`@@trancount > 0`) when `@ShowPlan = 0`. Runs with `SET NOCOUNT ON` and inherits the caller's `XACT_ABORT` setting. Acquires an exclusive transaction-scoped application lock (`z.usp_RenamePartition`, `@LockTimeout = 0`) in `@DatabaseName`, locks all affected tables and external FK-related tables in deterministic `object_id` order, and wraps DDL execution in `SAVE TRANSACTION z_usp_RenamePartition` (rolling back to the savepoint if `xact_state() = 1` and rethrowing the error).
2. **1-hop execution**: Used when neither target name collides with a source name under the target database's collation (for example, renaming both function and scheme to new names, or renaming only the scheme to a new name). Creates the new partition object(s), drops deduplicated foreign keys once, creates empty staging tables on the new scheme with exact columns and per-partition compression, switches all partitions `1..fanout`, drops the empty source tables, renames staging tables and PK/UQ constraints to their original names, and drops the old scheme/function.
3. **2-hop execution**: Used when keeping the scheme name while renaming the function, or performing a case-only rename in a case-insensitive database. Switches tables onto a temporary partition scheme (and temporary function when needed), drops the empty source tables and old partition object(s), creates the final partition object(s), creates the final tables directly under their original names and original constraint/index names, switches all partitions back, and drops the temporary objects.
4. **Metadata restoration**: Restores defaults, CHECK constraints, deduplicated foreign keys (self, internal, outbound, and inbound), explicit table ownership and object/column permissions, DML triggers (preserving `ANSI_NULLS`, `QUOTED_IDENTIFIER`, `EXECUTE AS` principals, target binding, disabled state, and `First`/`Last` order), and identity continuity (`DBCC CHECKIDENT`) once after all switches complete.

### Prerequisites & Limitations

- Requires SQL Server 2019 (15.x) or later.
- **1:1 partition function and scheme**: Partition functions referenced by more than one partition scheme are rejected. Functions with zero schemes are supported when renaming the function alone; schemes with zero tables are supported.
- **Standalone**: Does not update `z.PartitionedTableDataRetention` or any other metadata table. Update retention policies separately if the renamed partition function has a configured policy.
- **Partition-aligned tables only**: Every index on every table using the scheme must be enabled, partition-aligned on the same scheme and column, and of a supported type (rowstore or columnstore). Standalone partitioned nonclustered indexes on tables whose base does not use the scheme, and partitioned non-table objects (such as partitioned indexed views), are rejected.
- **Unsupported table/index features**: Memory-optimized, temporal, FileTable, graph, FILESTREAM, CDC, Change Tracking, replicated, and full-text tables; XML, spatial, disabled, hypothetical, and ordered/data-clustered columnstore indexes; XML compression; sparse, column-set, generated, hidden, encrypted, masked, rule-bound, legacy `ANSI_PADDING OFF`, and standalone bound-default columns; and encrypted or CLR DML triggers.
- **Schema-bound references**: Tables referenced by `WITH SCHEMABINDING` objects (such as indexed views or schema-bound functions) cannot be switched; drop and recreate those objects around `z.usp_RenamePartition` inside the same caller transaction.
- **Statistics and extended properties**: `ALTER TABLE ... SWITCH` does not transfer table or index statistics histograms to the newly created tables, and extended properties are not copied.
- **Distributed transactions**: Distributed (MSDTC) transactions are not supported because execution uses `SAVE TRANSACTION`.
