# Partition reference

[Partition](../readme.md)

Choose an object below to configure retention policies, build or apply date-range boundary plans, run automatic retention maintenance, copy partition objects across databases, or atomically rename partition functions and schemes. Start with [usage and previews](../usage.md) for end-to-end workflows, and see [architecture and troubleshooting](../architecture.md) for diagrams, locking/transaction rules, and operational limits.

## Tables

| Object | Responsibility |
| --- | --- |
| [z.PartitionedTableDataRetention](z.PartitionedTableDataRetention.md) | Stores per-partition-function boundary creation, retention, and archive policies (also documents the shared System generic partition functions and schemes `PF_SchemaZPartitionGeneric`, `PS_SchemaZPartitionGeneric`, `PF_SchemaZPartitionGenericDateTime`, and `PS_SchemaZPartitionGenericDateTime`) |

> Note: `PF_SchemaZPartitionGeneric`, `PS_SchemaZPartitionGeneric`, `PF_SchemaZPartitionGenericDateTime`, and `PS_SchemaZPartitionGenericDateTime` are installed by System baseline ([SchemaZPartitionGeneric.sql](../../../baseline/2010%20Partitions/SchemaZPartitionGeneric.sql)) and documented alongside policy configuration in [z.PartitionedTableDataRetention](z.PartitionedTableDataRetention.md#shared-generic-partition-functions-and-schemes).

## Functions

| Object | Responsibility |
| --- | --- |
| [z.fn_BuildQueryCreatePartitionForDateRange](z.fn_BuildQueryCreatePartitionForDateRange.md) | Generates ordered `NEXT USED` and `SPLIT RANGE` SQL to add missing date-range boundaries without executing DDL |
| [z.fn_BuildQueryForcePartitionRetentionPolicy](z.fn_BuildQueryForcePartitionRetentionPolicy.md) | Generates ordered atomic recovery, future-boundary, and expiration/merge SQL for a partition function and explicit UTC date (source filename omits `Partition`: `z.fn_BuildQueryForceRetentionPolicy.sql`) |

## Boundary and retention procedures

| Object | Responsibility |
| --- | --- |
| [z.usp_CreatePartitionForDateRange](z.usp_CreatePartitionForDateRange.md) | Previews or executes standalone date-range boundary additions under the per-function maintenance lock |
| [z.usp_ForcePartitionRetentionPolicy](z.usp_ForcePartitionRetentionPolicy.md) | Previews or executes configured policies from `z.PartitionedTableDataRetention` across one or all partition functions |

## Partition copy and rename procedures

| Object | Responsibility |
| --- | --- |
| [z.usp_CopyPartitionFunction](z.usp_CopyPartitionFunction.md) | Scripts or copies partition functions (preserving range side, key type, and typed boundaries) across databases on the same instance |
| [z.usp_CopyPartitionScheme](z.usp_CopyPartitionScheme.md) | Scripts or copies single- and multi-filegroup `ROWS` partition schemes (preserving active destinations and `NEXT USED` slots) across databases on the same instance |
| [z.usp_RenamePartition](z.usp_RenamePartition.md) | Atomically renames a partition function and/or its single partition scheme inside a caller transaction via metadata-only partition switching |

## Data initialization procedures

| Object | Responsibility |
| --- | --- |
| [z.usp_DataInitialization_PartitionedTableDataRetention](z.usp_DataInitialization_PartitionedTableDataRetention.md) | Seeds missing monthly retention policies for `PF_SchemaZPartitionGeneric` and `PF_SchemaZPartitionGenericDateTime` during System post without overwriting existing rows |
