# z.PartitionedTableDataRetention

[Partition](../readme.md) | [Reference](readme.md) | [Source](../../baseline/2020%20Tables/z.PartitionedTableDataRetention.sql)

## Purpose and behavior

Stores partition-boundary creation, retention, and archive policies keyed by `PartitionFunctionName`. Each row governs every partition scheme, table, and index that uses that partition function.

[z.usp_ForcePartitionRetentionPolicy](z.usp_ForcePartitionRetentionPolicy.md) reads rows from this table to plan and execute future boundary creation and expired-partition switch-out. During installation and updates, [z.usp_DataInitialization_PartitionedTableDataRetention](z.usp_DataInitialization_PartitionedTableDataRetention.md) inserts missing default policies for the shared System partition functions (`PF_SchemaZPartitionGeneric` and `PF_SchemaZPartitionGenericDateTime`) without overwriting existing customized rows.

## Columns and defaults

| Column | Type | Required | Default and meaning |
| --- | --- | --- | --- |
| `PartitionFunctionName` | `nvarchar(128)` | Yes | Primary key (`PK_z_PartitionedTableDataRetention`). Name of the database partition function to maintain. |
| `PartitionRangeType` | `varchar(20)` | Yes | `'Monthly'` (`DF_z_PartitionedTableDataRetention_PartitionRangeType`). Period unit: `'Minute'`, `'Hourly'`, `'Daily'`, `'Weekly'`, `'Monthly'`, or `'Yearly'`. `Weekly` starts Monday in UTC independently of `DATEFIRST`. |
| `PartitionRangeTypeInterval` | `int` | Yes | `1` (`DF_z_PartitionedTableDataRetention_PartitionRangeTypeInterval`). Number of periods between consecutive boundaries. Must be positive (`> 0`). |
| `ForwardedPartitionCount` | `int` | Yes | `3` (`DF_z_PartitionedTableDataRetention_ForwardedPartitionCount`). Number of future period boundaries to maintain ahead of the current UTC period (`0` disables future boundary creation). |
| `NextPartitionFileGroup` | `nvarchar(128)` | Yes | No default. Writable row filegroup for future splits; `'Default'` or `'[Default]'` resolves to the database default row filegroup. On `RANGE LEFT` recovery splits, the first split preserves each scheme's original tail filegroup and subsequent splits use this setting. |
| `PartitionsToKeep` | `int` | Yes | `12` (`DF_z_PartitionedTableDataRetention_PartitionsToKeep`). Nonnegative cutoff distance in period increments before the current UTC period start; `-1` disables expiration while keeping future-boundary maintenance active. |
| `ArchivedSwappedPartitions` | `bit` | No | `1` (`DF_z_PartitionedTableDataRetention_ArchivedSwappedPartitions`). `1` retains switched-out expired partitions as same-schema tables (`<Table>_Partition_YYYYMMDD` or `_YYYYMMDD_HHMM`); `0` drops them inside the maintenance transaction. `NULL` is rejected at maintenance time. |

## Constraints and operational limits

- **Primary key**: `PK_z_PartitionedTableDataRetention` on `(PartitionFunctionName)`.
- **Check constraint**: `[z_PartitionedTableDataRetention:Supported PartitionRangeType are Minute, Hourly, Daily, Weekly, Monthly, Yearly]` restricts `PartitionRangeType` to `'Minute'`, `'Hourly'`, `'Daily'`, `'Weekly'`, `'Monthly'`, `'Yearly'`.
- **No catalog foreign key or numeric checks**: The table does not enforce a foreign key to `sys.partition_functions` or check constraints on `PartitionRangeTypeInterval`, `ForwardedPartitionCount`, `PartitionsToKeep`, `NextPartitionFileGroup`, or `ArchivedSwappedPartitions`; [z.fn_BuildQueryForcePartitionRetentionPolicy](z.fn_BuildQueryForcePartitionRetentionPolicy.md) validates all of these before planning or execution.
- **Seeded vs. table defaults**: Table defaults use `PartitionsToKeep = 12` and `ArchivedSwappedPartitions = 1`, whereas [z.usp_DataInitialization_PartitionedTableDataRetention](z.usp_DataInitialization_PartitionedTableDataRetention.md) seeds `PF_SchemaZPartitionGeneric` and `PF_SchemaZPartitionGenericDateTime` with `PartitionsToKeep = 2` and `ArchivedSwappedPartitions = 0`.
- **Retention horizon**: Expiration selects boundaries at or before the current UTC period start minus `PartitionsToKeep * PartitionRangeTypeInterval` periods, rather than evaluating individual row timestamps. Shared functions, range direction (`LEFT` vs. `RIGHT`), and index topology determine the actual plan.

## Shared generic partition functions and schemes

System baseline ([SchemaZPartitionGeneric.sql](../../../baseline/2010%20Partitions/SchemaZPartitionGeneric.sql)) defines two shared partition function/scheme pairs that start empty (no boundaries) on the `[Default]` filegroup:

| Partition function | Partition scheme | Key type | Range direction | Intended use |
| --- | --- | --- | --- | --- |
| `PF_SchemaZPartitionGeneric` | `PS_SchemaZPartitionGeneric` | `bigint` | `RANGE LEFT` | Datetime-encoded `bigint` System IDs (`z.fn_GenerateZSequenceID` / `z.SeqGeneralID`) |
| `PF_SchemaZPartitionGenericDateTime` | `PS_SchemaZPartitionGenericDateTime` | `datetime` | `RANGE RIGHT` | Standard `datetime` keys |

Deployment creates missing definitions when the System baseline is eligible (`0.0.0` or `0.0.1`), and does not alter existing definitions if customized. Because a policy applies to the entire partition function, any user table placed on a shared System scheme inherits that function's retention and archive policy.

## Example

```sql
-- Inspect shipped policies for the shared System partition functions
select *
from z.PartitionedTableDataRetention
where PartitionFunctionName in (N'PF_SchemaZPartitionGeneric', N'PF_SchemaZPartitionGenericDateTime');

-- Configure a custom monthly policy keeping 6 intervals and retaining switched-out tables
insert into z.PartitionedTableDataRetention
(
	PartitionFunctionName,
	PartitionRangeType,
	PartitionRangeTypeInterval,
	ForwardedPartitionCount,
	NextPartitionFileGroup,
	PartitionsToKeep,
	ArchivedSwappedPartitions
)
values (N'PF_Orders', 'Monthly', 1, 3, N'Default', 6, 1);
```

## Dependencies

None. Read by [z.usp_ForcePartitionRetentionPolicy](z.usp_ForcePartitionRetentionPolicy.md) and seeded by [z.usp_DataInitialization_PartitionedTableDataRetention](z.usp_DataInitialization_PartitionedTableDataRetention.md).
