# z.usp_DataInitialization_PartitionedTableDataRetention

[Partition](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_DataInitialization_PartitionedTableDataRetention.sql)

## Purpose and behavior

Idempotently seeds default retention policies in [z.PartitionedTableDataRetention](z.PartitionedTableDataRetention.md) for the two shared System partition functions (`PF_SchemaZPartitionGeneric` and `PF_SchemaZPartitionGenericDateTime`) whenever those partition functions exist in `sys.partition_functions` and do not yet have a policy row.

Each missing row is inserted with:

- `PartitionRangeType = 'Monthly'`
- `PartitionRangeTypeInterval = 1`
- `ForwardedPartitionCount = 3`
- `NextPartitionFileGroup = N'Default'`
- `PartitionsToKeep = 2`
- `ArchivedSwappedPartitions = 0`

Existing rows in `z.PartitionedTableDataRetention` are never modified or overwritten, so customized retention windows or archive settings are preserved across deployments and upgrades. Note that these shipped policy values (`PartitionsToKeep = 2`, `ArchivedSwappedPartitions = 0`) intentionally differ from the table column defaults (`12` and `1`).

## Parameters and defaults

None.

## Results and side effects

No result set. Uses `MERGE ... WHEN NOT MATCHED THEN INSERT` to add missing rows for `PF_SchemaZPartitionGeneric` and `PF_SchemaZPartitionGenericDateTime` when the corresponding partition functions exist in the current database.

## Transactions, permissions, and limits

- Runs with `SET NOCOUNT, XACT_ABORT ON`. Safe to run repeatedly or inside a deployment transaction.
- Called automatically by System post-deployment scripts during installation and updates.
- Requires `INSERT` (and `SELECT` for `MERGE`) on `z.PartitionedTableDataRetention`, plus `VIEW DEFINITION` / catalog visibility on `sys.partition_functions`.

## Example

```sql
exec z.usp_DataInitialization_PartitionedTableDataRetention;
```

## Dependencies

[z.PartitionedTableDataRetention](z.PartitionedTableDataRetention.md), `sys.partition_functions`.
