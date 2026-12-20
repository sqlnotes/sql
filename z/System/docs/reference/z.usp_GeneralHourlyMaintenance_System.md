# z.usp_GeneralHourlyMaintenance_System

[System](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_GeneralHourlyMaintenance_System.sql)

## Purpose and behavior

Runs System's routine hourly maintenance tasks in the current database:

1. Enforces configured partition retention policies by calling [z.usp_ForcePartitionRetentionPolicy](../../010-Partition/docs/reference/z.usp_ForcePartitionRetentionPolicy.md).
2. Enables SQL Server's `large value types out of row` table option on all eligible tables by calling [z.usp_SetLargeValueOutOfRow](z.usp_SetLargeValueOutOfRow.md).

[z.usp_GeneralHourlyMaintenance](z.usp_GeneralHourlyMaintenance.md) discovers and invokes this procedure automatically during hourly maintenance.

## Parameters and defaults

None.

## Results and side effects

No result set.

- Partition retention enforcement follows the configured policies in [z.PartitionedTableDataRetention](../../010-Partition/docs/reference/z.PartitionedTableDataRetention.md) and can split, switch, archive, or remove data according to those policies.
- [z.usp_SetLargeValueOutOfRow](z.usp_SetLargeValueOutOfRow.md) updates the `large value types out of row` option on every eligible table in the current database where it is currently off.

## Transactions, permissions, and limits

- **Transactions**: Sets `nocount on`. The two maintenance steps are not wrapped in a single transaction.
- **Permissions**: Requires `EXECUTE` on `z.usp_GeneralHourlyMaintenance_System`, [z.usp_ForcePartitionRetentionPolicy](../../010-Partition/docs/reference/z.usp_ForcePartitionRetentionPolicy.md), and [z.usp_SetLargeValueOutOfRow](z.usp_SetLargeValueOutOfRow.md), along with the underlying DDL/partition and `ALTER` table permissions those procedures require.

## Example

```sql
exec z.usp_GeneralHourlyMaintenance_System;
```

## Dependencies

[z.usp_ForcePartitionRetentionPolicy](../../010-Partition/docs/reference/z.usp_ForcePartitionRetentionPolicy.md), [z.usp_SetLargeValueOutOfRow](z.usp_SetLargeValueOutOfRow.md).
