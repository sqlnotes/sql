# Using Partition

[Partition](readme.md) · [Architecture and troubleshooting](architecture.md) · [Partition reference](reference/readme.md)

Start by inspecting the policy for your partition function and previewing its plan before executing maintenance—especially when multiple tables share the function or `ArchivedSwappedPartitions = 0` allows expired rows to be dropped.

## Inspect and configure a retention policy

Query [z.PartitionedTableDataRetention](reference/z.PartitionedTableDataRetention.md) to inspect the two policies shipped for Schema Z's shared partition functions, or filter by your own partition function name:

```sql
select *
from z.PartitionedTableDataRetention
where PartitionFunctionName in (N'PF_SchemaZPartitionGeneric', N'PF_SchemaZPartitionGenericDateTime');
```

During installation and updates, [z.usp_DataInitialization_PartitionedTableDataRetention](reference/z.usp_DataInitialization_PartitionedTableDataRetention.md) seeds missing generic policies as `Monthly` / interval `1`, `3` future boundaries, `PartitionsToKeep = 2`, and `ArchivedSwappedPartitions = 0` without overwriting existing rows. Table column defaults use `PartitionsToKeep = 12` and `ArchivedSwappedPartitions = 1`.

## Preview and execute automatic retention maintenance

Preview first with `@ShowPlan = 1` (no copies, locks, or DDL are executed):

```sql
exec z.usp_ForcePartitionRetentionPolicy
	@PartitionFunctionName = N'PF_SchemaZPartitionGeneric',
	@ShowPlan = 1;
```

The preview returns `PartitionFunctionName`, `Ordinal`, `Action`, `TableName`, `PartitionNumber`, and `SQL`. Because each action covers every table using the partition function, `TableName` is `NULL` and affected tables appear inside `SQL`. For a reproducible calculation against a fixed UTC timestamp, query [z.fn_BuildQueryForcePartitionRetentionPolicy](reference/z.fn_BuildQueryForcePartitionRetentionPolicy.md) directly with an explicit `@Today`.

Execute the policy (without a caller transaction and with `IMPLICIT_TRANSACTIONS OFF`):

```sql
-- Execute a single policy
exec z.usp_ForcePartitionRetentionPolicy
	@PartitionFunctionName = N'PF_SchemaZPartitionGeneric';

-- Or execute all configured policies
exec z.usp_ForcePartitionRetentionPolicy;
```

- Each recovery (`ExtendBoundaries`) or expired-boundary (`ExpireBoundary`) action commits in its own transaction across all affected tables; a later failure does not roll back earlier committed actions.
- `PartitionsToKeep = -1` disables expiration while continuing future-boundary maintenance.
- `ArchivedSwappedPartitions = 1` keeps switched-out expired partitions as same-schema tables (`<Table>_Partition_YYYYMMDD`, or `_YYYYMMDD_HHMM` for `Minute`/`Hourly`); `0` drops them inside the transaction. No archive transport to another server occurs.

### Monthly retention horizon example

For regular monthly `RANGE RIGHT` boundaries with interval `1`, running in October 2026 with `PartitionsToKeep = 1` sets the cutoff to `2026-09-01`:

- Data before `2026-09-01` expires; September and the current October remain.
- The `2026-09-01` boundary is merged, leaving the oldest catch-all partition ending at `2026-10-01`.
- The retained table suffix identifies the removed upper boundary rather than a month label: August data switched out at `2026-09-01` uses `<Table>_Partition_20260901`.
- Because a catch-all partition can span multiple missed months, `PartitionsToKeep` does not guarantee an exact count of physical partitions or months of data, and maintenance does not backfill missing historical boundaries.

## Add standalone date-range boundaries

Use [z.fn_BuildQueryCreatePartitionForDateRange](reference/z.fn_BuildQueryCreatePartitionForDateRange.md) and [z.usp_CreatePartitionForDateRange](reference/z.usp_CreatePartitionForDateRange.md) when you only need to add boundaries for a date range without expiring data:

```sql
-- Preview via table-valued function
select Ordinal, Date, SQL
from z.fn_BuildQueryCreatePartitionForDateRange
(
	null,
	N'PF_SchemaZPartitionGeneric',
	'Monthly',
	1,
	'2026-11-01',
	'2027-01-01',
	null,
	N'Default'
)
order by Ordinal;

-- Preview via procedure, resolving the partition function from a table
exec z.usp_CreatePartitionForDateRange
	@ObjectName = N'dbo.YourPartitionedTable',
	@PartitionRangeType = 'Monthly',
	@DateFrom = '2026-11-01',
	@DateTo = '2027-01-01',
	@ShowPlan = 1;

-- Execute (omit @ShowPlan or pass 0)
exec z.usp_CreatePartitionForDateRange
	@ObjectName = N'dbo.YourPartitionedTable',
	@PartitionRangeType = 'Monthly',
	@DateFrom = '2026-11-01',
	@DateTo = '2027-01-01';
```

- Both rounded endpoints are included, and `@NumberOfPartitions` counts interval increments (negative values extend backward).
- Validation failures return executable error text in a plan row rather than throwing during TVF selection.
- `z.usp_CreatePartitionForDateRange` shares the per-function maintenance semaphore lock but splits directly without populated-tail switch-aside recovery; use `z.usp_ForcePartitionRetentionPolicy` when a populated tail must be held aside during splits.

## Copy partition functions and schemes across databases

Use [z.usp_CopyPartitionFunction](reference/z.usp_CopyPartitionFunction.md) followed by [z.usp_CopyPartitionScheme](reference/z.usp_CopyPartitionScheme.md) to copy partition definitions between databases on the same SQL Server instance using idempotent existence checks:

```sql
-- 1. Preview generated scripts (optional)
exec z.usp_CopyPartitionFunction
	@SourceDatabaseName = N'AppDB',
	@ShowPlan = 1;

exec z.usp_CopyPartitionScheme
	@SourceDatabaseName = N'AppDB',
	@TargetDatabaseName = N'AppDB_Copy',
	@ShowPlan = 1;

-- 2. Copy functions first, then schemes
exec z.usp_CopyPartitionFunction
	@SourceDatabaseName = N'AppDB',
	@TargetDatabaseName = N'AppDB_Copy';

exec z.usp_CopyPartitionScheme
	@SourceDatabaseName = N'AppDB',
	@TargetDatabaseName = N'AppDB_Copy';
```

Unused `PF_SchemaZ*` and `PS_SchemaZ*` objects are skipped automatically when Schema Z is installed in `@SourceDatabaseName` and no single name filter is supplied. Non-default source `ROWS` filegroups must already exist and be writable in `@TargetDatabaseName`.

## Rename a partition function or scheme atomically

Use [z.usp_RenamePartition](reference/z.usp_RenamePartition.md) inside a caller-managed transaction to rename a partition function and/or its single partition scheme via metadata-only partition switching:

```sql
-- 1. Preview renaming both function and scheme (1-hop)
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

`z.usp_RenamePartition` is standalone and does not update `z.PartitionedTableDataRetention`; update any matching policy row separately.

## Scheduling

System root post calls `z.usp_CreateAllServiceJobs` during installation and updates to create or reconcile the hourly general-maintenance SQL Agent job, which invokes partition retention maintenance. Newly created jobs are enabled; existing enabled/disabled state is preserved.
