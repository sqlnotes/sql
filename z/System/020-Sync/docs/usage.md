# Using Sync (ETL patterns and examples)

[Sync](readme.md) · [Architecture and limitations](architecture.md) · [Framework reference](reference/readme.md)

Sync supports both **generated table replication** and **hand-authored ETL pipelines**. Today, `z.usp_SyncOne` executes a single config and `z.usp_SyncPublication` executes all active configs in a publication within the same database or across databases on the same SQL Server instance. When the external Sync application is available, the same tables, configs, filters, and lifecycle hooks will run cross-server synchronization without changing your metadata.

## Pattern 1: Generated Change Tracking replication (same-instance quick start)

Use `z.usp_SyncGenerateConfig` when you want Sync to generate the source queries and additive target DDL (schema, table, `v_<Table>_z_Interface` view, and `INSTEAD OF INSERT` merge trigger) automatically.

```sql
-- 1. Register source and target databases on the same SQL Server instance
insert into z.SyncConnection (ConnectionID, Name, DatabaseName)
values (2, N'Sales', N'Sales'), (3, N'Reporting', N'Reporting');

-- 2. Create a publication linking source and target
declare @PublicationID int;
exec z.usp_CreateSyncPublisher
	@PublisherName = N'SalesToReporting',
	@PublisherID = @PublicationID output,
	@SourceConnectionID = 2,
	@TargetConnectionID = 3,
	@SourceTransactionIsolationLevel = 'read committed';

-- 3. Generate the config and additive target DDL scripts
declare @ConfigID int;
exec z.usp_SyncGenerateConfig
	@PublicationID = @PublicationID,
	@FullTableName = N'dbo.Orders',
	@ConfigID = @ConfigID output,
	@SyncMethod = 'ChangeTracking';

-- 4. Run initial load (enables CT, deploys target DDL, copies rows)
exec z.usp_SyncOne @ConfigID = @ConfigID;

-- 5. Subsequent calls apply only incremental inserts, updates, and deletes
exec z.usp_SyncOne @ConfigID = @ConfigID;

-- Or run all active configs in the publication concurrently
exec z.usp_SyncPublication @PublicationID = @PublicationID;

-- 6. Inspect current status and non-empty run history
select ConfigName, Status, IsActive, IsInitializationCompleted, TotalRows, BatchCount, CurrentError
from z.v_SyncProgress
where ConfigID = @ConfigID;

select top (10) SyncHistoryID, TotalRows, BatchCount, StartDate, EndDate
from z.SyncHistory
where ConfigID = @ConfigID
order by SyncHistoryID desc;
```

**Notes**:
- `z.usp_SyncOne` automatically enables Change Tracking on the source database and table if it is not yet enabled.
- **Fresh initialization and retries**: Generated target DDL is additive and never drops or truncates the target table. Always ensure source and target resolve to different physical tables (separate databases or a distinct `@TargetTableName`), and clear the target table (`TRUNCATE TABLE`, or `DELETE` if foreign keys prevent truncate) before starting or retrying a fresh non-chunked initialization so pre-existing rows or rows deleted at the source after an interrupted attempt cannot linger.
- **Trailing delta and optional interleaving (`InitDeltaIntervalInSecond`)**: Non-`Snapshot` initializations automatically finish with a trailing delta pass (`InitDeltaIntervalInSecond = 0` by default). For multi-day initial loads where CT/CDC retention is tight, opt in with `InitDeltaIntervalInSecond > 0`—see [Architecture and limitations](architecture.md#copy-pipeline-and-lifecycle-hooks-zuspsynccopy) for retry behavior, retention clamping, and materialized-query/`snapshot` caveats.
- **Cancellation cleanup**: If a run is cancelled by client attention on an open connection, call `z.usp_SyncCleanup` on that same connection (or close/reset the connection) to release the session lock and mark progress `Failed`.

## Pattern 2: Generated RowVersion, CDC, and Snapshot syncs

`z.usp_SyncGenerateConfig` supports four `@SyncMethod` values:

```sql
-- RowVersion: requires an enabled, unfiltered rowstore index led by a rowversion/timestamp column
exec z.usp_SyncGenerateConfig
	@PublicationID = @PublicationID,
	@FullTableName = N'dbo.Products',
	@SyncMethod = 'RowVersion';

-- ChangeDataCapture: auto-enables CDC with capture instance SchemaZSync_dbo_Customers
exec z.usp_SyncGenerateConfig
	@PublicationID = @PublicationID,
	@FullTableName = N'dbo.Customers',
	@SyncMethod = 'ChangeDataCapture';

-- Snapshot into a different target table name (useful when syncing within the same database)
exec z.usp_SyncGenerateConfig
	@PublicationID = @PublicationID,
	@FullTableName = N'dbo.CountryLookup',
	@TargetTableName = N'rpt.CountryLookup_Copy',
	@SyncMethod = 'Snapshot';
```

- **`RowVersion`** emits `with (forceseek, index([...]))` and `option (use hint('DISABLE_OPTIMIZED_NESTED_LOOP'))` for predictable delta seeks; it does not track hard deletes.
- **`ChangeDataCapture`** aligns the initial checkpoint to `sys.dm_db_log_stats(db_id())` `log_end_lsn` so lagged capture during initial load does not leave deleted rows orphaned on the target.
- **`@AlternatePrimaryKey`** overrides the columns used by the generated target `MERGE`. Choose only immutable columns; changing an alternate key at the source causes error `2627` on target `MERGE`.

## Pattern 3: Staging-table ETL with lifecycle hooks (`z.SyncConfigEvent`)

When you prefer set-based transformations, aggregations, or custom merge logic over a `v_<Table>_z_Interface` trigger, point `TargetObject` at a plain staging table and attach `Target` `PreBatch` / `PostBatch` (or `PreExecution` / `PostExecution`) scripts via `z.usp_CreateSyncConfig`.

```sql
-- Target database has:
--   staging.OrderSummary_Stage (OrderDate date, CustomerID int, OrderTotal money)
--   rpt.OrderSummary           (OrderDate date, CustomerID int, OrderTotal money)

declare @ConfigID int;
exec z.usp_CreateSyncConfig
	@PublicationID = @PublicationID,
	@Name = N'ETL-OrderSummary-Staging',
	@FilterID = 4, -- Snapshot (full refresh each run)
	@FilteredScript = N'
		select
			OrderDate  = cast(o.OrderDateUTC as date),
			CustomerID = o.CustomerID,
			OrderTotal = sum(o.Amount)
		from dbo.Orders o
		group by cast(o.OrderDateUTC as date), o.CustomerID;',
	@TargetObject = N'staging.OrderSummary_Stage',
	@BatchSize = 5000,
	@TargetPreExecutionScript = N'truncate table rpt.OrderSummary;',
	@TargetPreBatchScript = N'truncate table staging.OrderSummary_Stage;',
	@TargetPostBatchScript = N'
		merge rpt.OrderSummary as t
		using staging.OrderSummary_Stage as s
			on t.OrderDate = s.OrderDate and t.CustomerID = s.CustomerID
		when matched then update set t.OrderTotal = s.OrderTotal
		when not matched then insert (OrderDate, CustomerID, OrderTotal)
			values (s.OrderDate, s.CustomerID, s.OrderTotal);',
	@TargetPostExecutionScript = N'truncate table staging.OrderSummary_Stage;',
	@ConfigID = @ConfigID output;

exec z.usp_SyncOne @ConfigID = @ConfigID;
```

- `Target` `PreBatch` clears the staging table before each batch; `Target` `PostBatch` merges only when the batch delivered rows (`@@rowcount > 0`).
- Lifecycle hooks are available on all three sides (`Controller`, `Source`, and `Target`) for `PreExecution`, `PreBatch`, `PostBatch`, and `PostExecution`. Omitting or passing `null` for an event script parameter in `z.usp_CreateSyncConfig` removes any previously stored script for that slot.

## Pattern 4: Custom query and watermark ETL (`IdentityBack1000Rows` and `Back5MinuteForward1Hour`)

You do not need `z.usp_SyncGenerateConfig` to run incremental ETL. Use `z.usp_CreateSyncConfig` with any built-in (or custom) filter in `z.SyncFilter` and write your own `InitializationScript` and `FilteredScript` (including joins, filters, and calculated columns).

### Out-of-order identity feed (`IdentityBack1000Rows`, `FilterID = 6`)

When concurrent transactions insert identity values that can commit slightly out of order, `IdentityBack1000Rows` overlaps up to 1,000 rows below the previous watermark. Pair it with an idempotent target (`v_<Table>_z_Interface` merge trigger or staging-table merge):

```sql
exec z.usp_CreateSyncConfig
	@PublicationID = @PublicationID,
	@Name = N'ETL-AuditEvents-IdentityOverlap',
	@FilterID = 6, -- IdentityBack1000Rows
	@Param1 = N'dbo.AuditEvents',
	@InitializationScript = N'
		select EventID, EventType, Payload, CreatedAtUTC
		from dbo.AuditEvents
		where EventID <= @Param4Bigint;',
	@FilteredScript = N'
		select EventID, EventType, Payload, CreatedAtUTC
		from dbo.AuditEvents
		where (@Param3 is null or EventID > @Param3Bigint)
			and EventID <= @Param4Bigint;',
	@TargetObject = N'rpt.v_AuditEvents_z_Interface',
	@BatchSize = 2000;
```

A late commit further back than 1,000 rows can still be missed; add a custom row in `z.SyncFilter` if your workload needs a wider overlap.

### Sliding time-window ETL (`Back5MinuteForward1Hour`, `FilterID = 10`)

For tables indexed by a `datetime2` modification column, `Back5MinuteForward1Hour` computes a `-5 minute` lower bound in `@Param5` and a `+1 hour` upper bound in `@Param6`:

```sql
exec z.usp_CreateSyncConfig
	@PublicationID = @PublicationID,
	@Name = N'ETL-Invoices-TimeWindow',
	@FilterID = 10, -- Back5MinuteForward1Hour
	@Param1 = N'dbo.Invoices',
	@Param2 = N'ModifiedAtUTC',
	@InitializationScript = N'
		select InvoiceID, CustomerID, TotalAmount, ModifiedAtUTC
		from dbo.Invoices
		where ModifiedAtUTC <= cast(@Param4 as datetime2(7));',
	@FilteredScript = N'
		select InvoiceID, CustomerID, TotalAmount, ModifiedAtUTC
		from dbo.Invoices
		where ModifiedAtUTC >= cast(@Param5 as datetime2(7))
			and ModifiedAtUTC <= cast(@Param6 as datetime2(7));',
	@TargetObject = N'rpt.v_Invoices_z_Interface',
	@BatchSize = 2000;
```

## Pattern 5: Chunked, resumable multi-run initialization

For very large historical tables, loading everything in a single run can hold locks or grow logs excessively. Because `z.usp_SyncCopy` hands ownership of `@IsInitializationCompleted` to `@ControllerPostExecutionScript` whenever one is configured, you can slice initialization across multiple runs using `@Param5`/`@Param6` as a resumable cursor:

```sql
-- Example: backfill dbo.Ledger in 100,000-ID chunks before switching to incremental Identity sync
exec z.usp_CreateSyncConfig
	@PublicationID = @PublicationID,
	@Name = N'ETL-Ledger-ChunkedInit',
	@FilterID = 5, -- Identity (tracks max($identity) in @Param4)
	@Param1 = N'dbo.Ledger',
	@InitializationScript = N'
		declare @FromID bigint = isnull(@Param5Bigint, 0);
		declare @ToID   bigint = iif(@FromID + 100000 < @Param4Bigint, @FromID + 100000, @Param4Bigint);
		select LedgerID, AccountID, Amount, PostedAtUTC
		from dbo.Ledger
		where LedgerID > @FromID and LedgerID <= @ToID;',
	@FilteredScript = N'
		select LedgerID, AccountID, Amount, PostedAtUTC
		from dbo.Ledger
		where LedgerID > @Param3Bigint and LedgerID <= @Param4Bigint;',
	@TargetObject = N'rpt.v_Ledger_z_Interface',
	@BatchSize = 5000,
	@ControllerPostExecutionScript = N'
		if @IsInitializationCompleted = 0
		begin
			declare @NextCursor bigint = isnull(@Param5Bigint, 0) + 100000;
			if @NextCursor >= @Param4Bigint
			begin
				select @Param5 = null, @IsInitializationCompleted = 1;
			end
			else
			begin
				select @Param5 = @NextCursor, @IsInitializationCompleted = 0;
			end
		end;';
```

Each `z.usp_SyncOne` call copies one 100,000-ID slice and saves `@Param5` to `z.SyncProgress` with `IsInitializationCompleted = 0`. Once `@NextCursor` reaches `@Param4Bigint`, `Controller` `PostExecution` flips `@IsInitializationCompleted = 1` and subsequent runs use `FilteredScript`.

## Pattern 6: Customizing target interface triggers and opt-in helpers

Every `TRI_v_<TargetTable>_z_Interface` trigger generated by `z.usp_SyncGenerateScripts` includes two **commented-out** blocks you can enable when needed:

1. **Initialization vs. delta indicator**: Reads `SESSION_CONTEXT(N'z.Sync.IsInitializationCompleted')` (`0` = initialization, `1` = incremental delta, defaulting to `1` when unset). Use this if your target trigger needs to skip expensive delta-only side effects during initial load.
2. **Cross-batch unique-key conflict resolution**: When a unique value moves between primary keys across a batch boundary (for example, `ID = 1` changes `Code` from `'A'` to `'B'` while `ID = 2` takes `'A'`, and CT/CDC/RowVersion delivers `ID = 2` first), inserting `ID = 2` raises error `2627` or `2601`. Uncommenting the generated pre-merge `delete t` statements removes the stale conflicting target row before `MERGE` runs:

```sql
/*
-- Uncomment to check whether this batch is part of initialization (0) or delta sync (1).
declare @IsInitializationCompleted bit = isnull(try_cast(session_context(N'z.Sync.IsInitializationCompleted') as bit), 1);
*/
/*
-- Uncomment to remove target rows holding a conflicting unique key on a different primary key before merge.
-- Review target foreign keys, triggers, and source isolation level before enabling.
-- UQ_dbo_Items_Code
delete t
from inserted s
    inner loop join [dbo].[Items] t on s.[Code] = t.[Code] and not (s.[ID] = t.[ID])
where isnull(s.__$IsDeleted, 0) = 0;
*/
```

- **How to enable**: Uncomment the block in `ScriptOrder = 4` of `z.SyncSubscriptionInitializationScript` and re-run `z.usp_SyncDeployTarget` (or `ALTER TRIGGER` directly on the target). Filtered unique indexes, unique indexes referencing `rowversion`/non-key computed columns, and indexes covering the `MERGE` key are excluded automatically.
- **Driver compatibility (`@UseVarcharDateTime = 1`)**: Pass `@UseVarcharDateTime = 1` to `z.usp_SyncGenerateConfig` or `z.usp_SyncGenerateScripts` when an external ETL driver does not support SQL Server `datetime2`—source queries convert `datetime`/`datetime2`/`datetimeoffset`/`time` to `varchar(100)` (style `121`) and the generated target interface converts them back.

## Pattern 7: Additive schema evolution without full reload

Because generated target DDL is additive and idempotent, you can push new or widened source columns and new indexes without reloading the target table:

```sql
-- 1. Refresh config queries and stored target DDL while preserving current watermarks
exec z.usp_SyncGenerateConfig
	@PublicationID = @PublicationID,
	@FullTableName = N'dbo.Orders',
	@SyncMethod = 'ChangeTracking',
	@NeedInitialize = 0,
	@UpdateAndInitializeWhenNeeded = 0;

-- 2. Apply the updated additive DDL to the target database
exec z.usp_SyncDeployTarget @PublicationID = @PublicationID;
```

- If an existing target index or default constraint blocks `ALTER COLUMN`, `z.usp_SyncDeployTarget` rolls back and raises the SQL Server error; drop the blocking object manually and re-run `z.usp_SyncDeployTarget`.
- Columns dropped from the source are not dropped automatically from the target. If a removed target column is `NOT NULL` without a default, alter or drop it manually before resuming sync.

## Preparing for cross-server synchronization (Phase 2)

Today, **`z.usp_SyncOne` and `z.usp_SyncPublication` copy data strictly within the local SQL Server instance** (same database or cross-database on the same instance). You can already model remote endpoints in `z.SyncConnection`:

```sql
-- Example Phase 2 connection registrations (for the upcoming external Sync application)
insert into z.SyncConnection (ConnectionID, Name, ConnectionString, DatabaseName, Description)
values
	(10, N'ProdOrdersServer', N'Server=tcp:prod-sql-01,1433;Database=Sales;Encrypt=True;...', null, N'Remote OLTP source'),
	(11, N'WarehouseServer',  N'Server=tcp:dw-sql-01,1433;Encrypt=True;...', N'EnterpriseDW', N'Remote warehouse target');
```

- Calling `z.usp_SyncOne` or `z.usp_SyncPublication` on a publication whose source or target connection has a non-null `ConnectionString` raises error `50000`.
- When the external Sync application is released, it will execute configs referencing these remote `z.SyncConnection` rows across separate Controller, Source, and Target servers using the exact same `z.SyncPublication`, `z.SyncConfig`, `z.SyncConfigEvent`, `z.SyncFilter`, and `z.SyncProgress` contracts—and will apply `SourceTransactionIsolationLevel` strictly to the source connection.
