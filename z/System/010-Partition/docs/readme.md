# Partition

[System documentation](../../docs/readme.md)

Partition keeps date-partitioned SQL Server tables ready for new data, switches out and either retains or drops expired partitions according to per-function policies, scripts or copies partition functions and schemes across same-instance databases, and provides standalone metadata-only partition renaming ([z.usp_RenamePartition](reference/z.usp_RenamePartition.md)).

- [Usage and previews](usage.md)
- [Architecture and troubleshooting](architecture.md)
- [Partition reference](reference/readme.md)

## Execution scope and prerequisites

A partition policy in [z.PartitionedTableDataRetention](reference/z.PartitionedTableDataRetention.md) is keyed by partition function and applies together to every partition scheme, table, and index using that function. The shared System schemes support datetime-encoded `bigint` IDs (`PF_SchemaZPartitionGeneric` / `PS_SchemaZPartitionGeneric`, `RANGE LEFT`) and `datetime` keys (`PF_SchemaZPartitionGenericDateTime` / `PS_SchemaZPartitionGenericDateTime`, `RANGE RIGHT`).

- **Destructive retention**: When `ArchivedSwappedPartitions = 0`, expired partitions are switched out and dropped inside the maintenance transaction, permanently deleting their rows. Preview with `@ShowPlan = 1` before running maintenance on shared or production functions.
- **Preserved storage, no transport**: `z.usp_CopyTableSchema` preserves each aligned index's selected-partition filegroup and compression independently. Partition does not apply a compression-by-age rebuild policy or transport archived tables to other servers.
- **Prerequisites**: Requires SQL Server 2019 or later and the shared System foundation. Maintenance execution (`@ShowPlan = 0`) requires no caller transaction and `IMPLICIT_TRANSACTIONS OFF`; [z.usp_RenamePartition](reference/z.usp_RenamePartition.md) requires an active caller-initiated transaction (`@@trancount > 0`).
