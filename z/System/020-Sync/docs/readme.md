# Sync

[System guide](../../docs/readme.md)

Sync provides configurable initial loads and incremental data transfers in two
phases:

- **Phase 1 (included here)**: SQL procedures (`z.usp_SyncOne`) perform local
  and same-instance ETL directly inside SQL Server.
- **Phase 2 (external client)**: A separate ETL application runs on the same
  schema, filter, and progress APIs to transfer data across local or remote
  SQL Server instances.

## Quick start

For same-instance transfers, register any non-local database in
`z.SyncConnection`, create a publication, generate the config and target DDL
scripts, and run `z.usp_SyncOne`:

```sql
-- Register source and target databases on the same SQL Server instance
insert into z.SyncConnection (ConnectionID, Name, DatabaseName)
values (2, N'Sales', N'Sales'), (3, N'Reporting', N'Reporting');

-- Create a publication
declare @PublicationID int;
exec z.usp_CreateSyncPublisher
	@PublisherName = N'SalesToReporting',
	@PublisherID = @PublicationID output,
	@SourceConnectionID = 2,
	@TargetConnectionID = 3;

-- Generate config + target table/interface/trigger scripts
exec z.usp_SyncGenerateConfig
	@PublicationID = @PublicationID,
	@FullTableName = N'dbo.Orders',
	@SyncMethod = 'ChangeTracking';

-- Run initial load (deploys target DDL first) and subsequent deltas
declare @ConfigName nvarchar(300) = z.fn_SyncGetConfigName(@PublicationID, N'dbo.Orders');
exec z.usp_SyncOne @ConfigName = @ConfigName;
```

**Prerequisites and safety**:

- Callers need permissions to read source catalog/data, enable Change Tracking
  or CDC when selected, and create or write target objects.
- Generated target DDL is additive and idempotent—it never drops the target
  table. Still ensure source and destination resolve to different physical
  tables (same schema/table in separate databases is valid, or pass
  `@TargetTableName` when syncing to a different table name).

## Core model

### Connections (`z.SyncConnection`)

- Connection `1` (`local`) is reserved for the Sync configuration database and
  must have both `ConnectionString` and `DatabaseName` set to `null`.
- Assign an explicit, unique `ConnectionID` (`<> 1`) for every additional
  connection; non-local rows cannot leave both `ConnectionString` and
  `DatabaseName` null.
- Each row has an `IsActive` flag (default `1`). Connection strings are stored
  as plain text.

| `ConnectionString` | `DatabaseName` | Target database |
| --- | --- | --- |
| Null | Null | The Sync configuration database (`local`) |
| Null | Set | The named database on the same SQL Server instance |
| Set | Null | The database in the connection string or login default (Phase 2) |
| Set | Set | The named database on the remote endpoint (Phase 2) |

### Publications (`z.SyncPublication`)

A publication groups configs sharing endpoints and execution settings:

- **Endpoints**: Required `SourceConnectionID` and `TargetConnectionID`
  referencing `z.SyncConnection` (both can be `1` for local-to-local transfers).
- **Concurrency & cadence**: `MaxInitializationTasks` (`> 0`, default `3`),
  `MaxIncrementalTasks` (`> 0`, default `3`), `IsActive` (default `1`), and
  `SyncIntervalInSecond` (`>= 0`, default `30`; `0` = no minimum; not yet
  enforced in `z.usp_SyncOne`).
- **Source isolation (`SourceTransactionIsolationLevel`)**: Defaults to
  `read uncommitted`; accepts `read uncommitted`, `read committed`,
  `repeatable read`, `snapshot`, or `serializable`.
  - In Phase 1 (`z.usp_SyncOne`), the isolation level applies at procedure
    scope across both source and target and is restored on exit.
  - In Phase 2, an external ETL app applies it only to its source connection.
  - `read uncommitted` can read uncommitted changes that later roll back;
    `snapshot` requires `ALLOW_SNAPSHOT_ISOLATION` on participating databases.

### Configs & lifecycle hooks (`z.SyncConfig`, `z.SyncConfigEvent`)

Each `z.SyncConfig` row belongs to a publication (`PublicationID`) and defines:

- **Scripts**: Optional `InitializationScript` (when `null`, `z.usp_SyncOne`
  runs `FilteredScript` with `@IsInitializationCompleted = 0`), required
  `FilteredScript`, and `FilterID` referencing `z.SyncFilter`.
- **Target & batching**: `TargetObject` (typically an `<Table>_Interface` view
  with an `INSTEAD OF INSERT` merge trigger, or a staging table) receives all
  columns selected by the source script, matched by name (every column must
  have a unique, non-empty name). `BatchSize` defaults to `1500` (`> 0` uses a
  fast-forward read-only API cursor; `<= 0` runs in a single batch).
- **Managing configs**: Use `z.usp_CreateSyncConfig` to upsert a config and
  reconcile its optional lifecycle event scripts (`@<Side><Event>Script`;
  omitting or passing `null` removes an existing script). Supply
  `@PublicationID` (input/output), `@PublicationName`, or both—`@PublicationID`
  takes precedence; supplying only `@PublicationName` creates or reuses the
  publication via `z.usp_CreateSyncPublisher` (with `local` connections).

Optional lifecycle scripts in `z.SyncConfigEvent` are keyed by
`(ConfigID, ExecutionSide, EventType)` across three sides—`Controller` (Sync
configuration DB), `Source`, and `Target`—so Phase 2 can span three separate
SQL Server instances:

| Event | Execution order | Notes |
| --- | --- | --- |
| `PreExecution` | `Controller` → `Source` → `Target` | Runs once before column discovery and copying. |
| `PreBatch` | `Controller` → `Source` → `Target` | Runs before each batch; in cursor mode (`BatchSize > 0`), also runs before the final zero-row fetch. |
| `PostBatch` | `Target` → `Source` → `Controller` | Runs only when the batch delivers rows (`@@rowcount > 0`). |
| `PostExecution` | `Target` → `Source` → `Controller` | Runs once after all batches complete. |

## Filters & script parameters

### Built-in filters (`z.SyncFilter`)

`z.usp_DataInitialization_SyncFilter` seeds ten built-in filters (each runs on
the source connection):

| `FilterID` | `Name` | Inputs (`@Param1`, `@Param2`) | Outputs (`@Param3`–`@Param6`, `@IsInitializationCompleted`) |
| --- | --- | --- | --- |
| `1` | `RowVersion` | — | Tracks `min_active_rowversion() - 1` (`binary(8)`) in `@Param3`/`@Param4`; sets `@Param3 = null` on init. |
| `2` | `ChangeTracking` | `@Param1` = source table | Tracks `change_tracking_current_version()` (`bigint`) in `@Param3`/`@Param4`; clamps `@Param3` to `change_tracking_min_valid_version` on incremental runs. |
| `3` | `ChangeDataCapture` | `@Param1` = source table | Tracks CDC LSNs (`binary(10)`) for `SchemaZSync_<Schema>_<Table>`. On init or null `@Param4`, aligns `@Param4` to `sys.dm_db_log_stats` `log_end_lsn` (requires `VIEW DATABASE STATE` / `VIEW DATABASE PERFORMANCE STATE`) so lagged capture does not orphan deletes; preserves `@Param4` on incremental runs until `sys.fn_cdc_get_max_lsn()` catches up. |
| `4` | `Snapshot` | — | Always sets `@IsInitializationCompleted = 0`. |
| `5` | `Identity` | `@Param1` = source table | Tracks `max($identity)` in `@Param3`/`@Param4`; initializes when `@IsInitializationCompleted = 0` or `@Param4` is null. |
| `6` | `IdentityBack1000Rows` | `@Param1` = source table | Replays up to 1,000 rows at or below the prior identity watermark through the new watermark (`@Param3` is the exclusive lower bound, or `null` at table start). |
| `7` | `Field` | `@Param1` = source table, `@Param2` = column | Tracks `max(<column>)` in `@Param3`/`@Param4`; initializes when `@IsInitializationCompleted = 0` or `@Param4` is null. |
| `8` | `RealTime` | — | Sets `@IsInitializationCompleted = 1` and `@Param4 = sysutcdatetime()`. |
| `9` | `RowVersionAndBigIntDate` | — | Tracks rowversion in `@Param3`/`@Param4` and hourly bigint-encoded date windows in `@Param5`/`@Param6`; resets `@Param3`/`@Param5`/`@Param6` on init. |
| `10` | `Back5MinuteForward1Hour` | `@Param1` = source table, `@Param2` = datetime2 column | Tracks `max(<column>)` in `@Param3`/`@Param4` and computes `-5 min` / `+1 hour` bounds in `@Param5`/`@Param6`. |

For `IdentityBack1000Rows` (for example, when identity inserts commit out of
order), filter with a target merge:

```sql
where (@Param3 is null or ID > @Param3Bigint)
    and ID <= @Param4Bigint
```

A late commit below the 1,000-row overlap can still be missed; define a custom
filter if your workload requires a wider window.

### Uniform script parameter contract

All dynamic scripts (`z.SyncFilter.Script`, `InitializationScript`,
`FilteredScript`, and `z.SyncConfigEvent.Script`) share one parameter contract:

| Parameter(s) | Type | Direction & persistence |
| --- | --- | --- |
| `@ConfigID`, `@PublicationID` | `int` | Input to all scripts. |
| `@IsInitializationCompleted` | `bit` | `0` = initialization, `1` = incremental. `output` in filter and event scripts; persisted to `z.SyncProgress` on success. |
| `@Param1`, `@Param2` | `sql_variant` | Loaded from `z.SyncConfig`. `output` in filter and event scripts (in-memory only; never written back to `z.SyncConfig`). |
| `@Param3`–`@Param6` | `sql_variant` | Saved watermark/state slots in `z.SyncProgress`. `output` in filter and event scripts; persisted on success. |
| `@Param1Bigint`–`@Param6Bigint` | `bigint` | Passed to source and event scripts (not filter scripts). Computed via `z.fn_SqlVariantToBigint` for numeric, numeric-string, and `<= 8`-byte binary values (dates, `uniqueidentifier`, 10-byte CDC LSNs, and non-numeric strings resolve to `null`), and recomputed after each event script. |

## Execution, progress & schema evolution

### Running Sync (`z.usp_SyncOne`, `z.usp_SyncCopy`)

- **Guardrails & locking**: `z.usp_SyncOne` requires same-instance connections
  (null connection strings) and forbids an active caller transaction
  (`@@trancount > 0` throws `50000`). Inactive/missing configs print a message
  and return. Active configs acquire a per-config session semaphore
  (`z.Sync:<ConfigID>`, `@LockTimeout = 0`) and exit cleanly if already running.
- **Run sequence**: `z.usp_SyncOne` auto-enables CT/CDC on the source DB and
  table when needed, evaluates the filter (`z.usp_SyncEvaluateFilter`), deploys
  stored target DDL via `z.usp_SyncDeployTarget` when initialization is needed,
  and delegates data transfer to `z.usp_SyncCopy`. On error, it rolls back any
  open transaction, records the error in `z.SyncProgress`, releases the
  semaphore, and rethrows when `@RaiseError = 1`.
- **Copy mechanics (`z.usp_SyncCopy`)**:
  - Resolves source columns via `sys.dm_exec_describe_first_result_set` after
    `PreExecution` (rejecting metadata errors, zero/unnamed/duplicate columns,
    and 4-part server-qualified `TargetObject` names; defaults missing schema
    to `dbo` when a target DB is given).
  - Sets `SESSION_CONTEXT(N'z.Sync.IsInitializationCompleted')` (`0` = init,
    `1` = delta) for the copy duration, refreshes it after `PreBatch` scripts
    when configured, and restores any prior value on exit (including on error).
    Phase 2 clients can set the same key on their target connection.
  - When `Controller` `PostExecution` is `null` and
    `@IsInitializationCompleted = 0`, `z.usp_SyncCopy` automatically sets
    `@IsInitializationCompleted = 1` upon completion. When `Controller`
    `PostExecution` is configured, it owns `@IsInitializationCompleted`
    (enabling multi-run/resumable initialization via `@Param5`/`@Param6`).

### Progress & history (`z.SyncProgress`, `z.v_SyncProgress`, `z.SyncHistory`)

- **`z.SyncProgress`** stores current run timestamps, session/client metadata
  (`SourceSessionID`, `TargetSessionID`, `HostName`, `ApplicationName`,
  `LoginName`), watermarks (`Param3`–`Param6`), `IsInitializationCompleted`,
  and error fields (`FirstErrorDate`, `CurrentErrorDate`, `CurrentError`,
  `LastError`, `ErrorCount`).
- **Checkpoints & failures**: Failed runs preserve prior watermarks. A
  subsequent successful run clears `CurrentError`, `FirstErrorDate`,
  `CurrentErrorDate`, and resets `ErrorCount = 0` while keeping `LastError`.
  `Identity`, `Field`, and `Back5MinuteForward1Hour` preserve their checkpoint
  when the upper bound is empty; `Snapshot` always resets
  `@IsInitializationCompleted = 0`.
- **`z.SyncHistory`** mirrors run fields and is written by
  `z.TRI_SyncProgress` only when a run succeeds with `TotalRows > 0`. It is
  partition-managed on `PS_SchemaZPartitionGeneric` with row compression using
  time-prefixed [`z.SeqGeneralID`](../../docs/reference/catalog.md#zseqgeneralid)
  keys (`010-Partition` manages boundaries/retention). Config and publication
  IDs use `z.SeqSyncConfig` and `z.SeqSyncPublication` (database-local, gaps
  allowed).
- **`z.v_SyncProgress`** joins config, publication, connections, filter, and
  progress to expose effective `IsActive` (bitwise AND), derived `Status`
  (`NotStarted`, `Running`, `Failed`, `Succeeded`), and throughput metrics.
  Via `z.TRI_v_SyncProgress`, updating `IsActive` updates only
  `z.SyncConfig.IsActive`, and deleting removes only `z.SyncProgress` rows.

### Schema evolution on existing target tables

Because generated target DDL is additive and idempotent, you can push source
schema updates (widening columns, adding columns or indexes) without reloading:

1. Run `z.usp_SyncGenerateConfig` with `@NeedInitialize = 0` (and
   `@UpdateAndInitializeWhenNeeded = 0` to keep the current `z.SyncProgress`
   watermark when adding columns). With `@GenerateInitializationScript = 1`
   (default), all 4 scripts in `z.SyncSubscriptionInitializationScript` are
   refreshed.
2. Run `exec z.usp_SyncDeployTarget @ConfigID = @ConfigID;` (or pass
   `@ConfigName` / `@PublicationID`) to apply the updated DDL on the target.

If a target index or default constraint blocks `ALTER COLUMN`,
`z.usp_SyncDeployTarget` rolls back and raises the SQL Server error; drop the
blocking object manually and re-run `z.usp_SyncDeployTarget` to apply the
column change and recreate the index/default. Columns removed from the source
are not dropped from the target—if a removed target column is `NOT NULL`
without a default, ETL fails until it is dropped or altered manually.

## Target trigger options & compatibility

### Opt-in trigger helpers (initialization flag & unique-key conflicts)

Every `TRI_<TargetTable>_Interface` trigger generated by
`z.usp_SyncGenerateScripts` includes two **commented-out** sections:

1. **Initialization vs. delta indicator**: Reads
   `SESSION_CONTEXT(N'z.Sync.IsInitializationCompleted')` (`0` = initialization,
   `1` = incremental/delta, defaulting to `1` when unset), populated by
   `z.usp_SyncCopy` (and optionally by Phase 2 external clients).
2. **Cross-batch unique-key conflict resolution**: When a unique value moves
   between primary keys (for example, `ID = 1` changes `Code` from `'A'` to
   `'B'`, `ID = 2` takes `'A'`, and a later update to `ID = 1` causes CT, CDC,
   or RowVersion ordering to deliver `ID = 2` ahead of `ID = 1` across a batch
   boundary), inserting `ID = 2` fails with error `2627` (*Violation of UNIQUE
   KEY constraint*) or `2601` (*Cannot insert duplicate key row ... with unique
   index*) and retries hit the same conflict.

   For eligible unique constraints and unique rowstore indexes,
   `z.usp_SyncGenerateScripts` emits one `delete t` statement per unique index
   before `MERGE` (driving from `inserted` with `inner loop join`, `NULL`-safe
   matching for nullable key columns, and `not (...)` on the `MERGE` match key).
   For example, with PK `ID`, non-nullable `UNIQUE` constraint
   `UQ_dbo_Items_Code (Code)`, and nullable `UNIQUE` index
   `IX_dbo_Items_AltCode (AltCode)`:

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
where isnull(s.___IsDeleted___, 0) = 0;
-- IX_dbo_Items_AltCode
delete t
from inserted s
    inner loop join [dbo].[Items] t on ((s.[AltCode] = t.[AltCode]) or (s.[AltCode] is null and t.[AltCode] is null)) and not (s.[ID] = t.[ID])
where isnull(s.___IsDeleted___, 0) = 0;
*/
```

- **How to enable**: Uncomment the desired block in `ScriptOrder = 4` of
  `z.SyncSubscriptionInitializationScript` and re-deploy via
  `z.usp_SyncDeployTarget` (or `ALTER TRIGGER` directly on the target). Unique
  constraints and indexes stay enabled.
- **Excluded automatically**: Filtered unique indexes, unique indexes
  referencing `rowversion`/`timestamp` or non-key computed columns, and indexes
  whose key columns already cover the `MERGE` match key.
- **Review before enabling**: Deleting the conflicting target row before its
  later delta arrives can fail (`NO ACTION`, error `547`) or silently alter
  child rows (`ON DELETE CASCADE` / `SET NULL`) if manual foreign keys exist on
  the target, fire `DELETE` then `INSERT` instead of `UPDATE` on custom target
  base-table triggers, create a temporary mid-run/partial-failure visibility
  gap, or drop a live row if `read uncommitted` reads an uncommitted conflict.

### Alternate primary key (`@AlternatePrimaryKey`)

Passing `@AlternatePrimaryKey` to `z.usp_SyncGenerateConfig` or
`z.usp_SyncGenerateScripts` changes the columns the generated `MERGE` uses to
match target rows. Choose columns that are immutable for the lifetime of a row.

If an alternate key value changes at the source (for example, `(ID = 1, Code = 'A')`
updates to `Code = 'B'` when `Code` is the alternate key), the incoming row no
longer matches target `Code = 'A'`, `MERGE` attempts to insert `ID = 1`, SQL
Server raises error `2627`, and the target retains `Code = 'A'`.

### Driver compatibility (`@UseVarcharDateTime = 1`)

For external ETL drivers that do not support SQL Server `datetime2`, pass
`@UseVarcharDateTime = 1` to `z.usp_SyncGenerateConfig` (or
`z.usp_SyncGenerateScripts`) so source queries convert `datetime`, `datetime2`,
`datetimeoffset`, and `time` columns to `varchar(100)` (style `121`) and the
generated target interface/trigger converts them back. Default is `0` (native
SQL Server types).

## Installation, dependencies & current scope

- **Baseline & tier**: Child subsystem of System at tier `020` (SQL Server
  2019+ baseline). Fresh-install baseline only—no rolling-upgrade migrations or
  compatibility aliases.
- **Dependencies**: Uses System semaphores, `z.fn_IsAmazonRDS`,
  `z.fn_GetFullErrorMessage`, `z.fn_SqlVariantToBigint`, and `z.usp_PrintString`.
  System's post stage runs `z.usp_DataInitialization_SyncFilter` and
  `z.usp_DataInitialization_SyncConnection` idempotently.
- **CDC defaults**: Capture instances use prefix `SchemaZSync`
  (`SchemaZSync_<Schema>_<Table>`) on the database default filegroup.
- **Current scope**: Phase 1 SQL procedures operate strictly within the local
  SQL Server instance (no linked servers or remote targets). Per-config
  `SyncIntervalInSecond` enforcement and Phase 2 external-client procedures
  remain open.

## Object reference

### Sequences

- [`z.SeqSyncConfig`](../baseline/1010%20Sequences/z.SeqSyncConfig.sql): allocates positive `int` IDs (`1`–`2147483647`, no cycle) for `z.SyncConfig.ConfigID`.
- [`z.SeqSyncPublication`](../baseline/1010%20Sequences/z.SeqSyncPublication.sql): allocates positive `int` IDs (`1`–`2147483647`, no cycle) for `z.SyncPublication.PublicationID`.

### Tables

- [`z.SyncConfig`](../baseline/2020%20Tables/z.SyncConfig.sql) ([FKs](../baseline/2030%20Foreign%20Keys/z.SyncConfig.sql)): config definitions (`PublicationID`, scripts, `FilterID`, `Param1`/`Param2`, `TargetObject`, `BatchSize` default `1500`, `IsActive`).
- [`z.SyncConfigEvent`](../baseline/2020%20Tables/z.SyncConfigEvent.sql) ([FKs](../baseline/2030%20Foreign%20Keys/z.SyncConfigEvent.sql)): optional lifecycle scripts keyed by `(ConfigID, ExecutionSide, EventType)`.
- [`z.SyncConnection`](../baseline/2020%20Tables/z.SyncConnection.sql): reusable endpoints (`ConnectionID = 1` reserved for `local`, plain-text `ConnectionString`, optional `DatabaseName`, `IsActive`).
- [`z.SyncFilter`](../baseline/2020%20Tables/z.SyncFilter.sql): stored filter scripts keyed by explicit integer `FilterID`.
- [`z.SyncHistory`](../baseline/2020%20Tables/z.SyncHistory.sql): partitioned run history for successful non-empty transfers (`PS_SchemaZPartitionGeneric`).
- [`z.SyncProgress`](../baseline/2020%20Tables/z.SyncProgress.sql) ([FKs](../baseline/2030%20Foreign%20Keys/z.SyncProgress.sql)): current run state, watermarks (`Param3`–`Param6`), and error tracking.
- [`z.SyncPublication`](../baseline/2020%20Tables/z.SyncPublication.sql) ([FKs](../baseline/2030%20Foreign%20Keys/z.SyncPublication.sql)): publication grouping, endpoints, task limits, interval, and `SourceTransactionIsolationLevel`.
- [`z.SyncSubscriptionInitializationScript`](../baseline/2020%20Tables/z.SyncSubscriptionInitializationScript.sql) ([FKs](../baseline/2030%20Foreign%20Keys/z.SyncSubscriptionInitializationScript.sql)): ordered target DDL scripts `(PublicationID, ConfigID, ScriptOrder, Script)` retained for idempotent re-deployment.

### Functions

- [`z.fn_SyncGetChangeDataCaptureInstanceName`](../modules/1010%20Functions/z.fn_SyncGetChangeDataCaptureInstanceName.sql): builds `SchemaZSync_<Schema>_<Table>` (defaults schema to `dbo`).
- [`z.fn_SyncGetConfigName`](../modules/1010%20Functions/z.fn_SyncGetConfigName.sql): builds `Pub<PublicationID>-<Schema>-<Table>`.

### Views

- [`z.v_SyncProgress`](../modules/1020%20Views/z.v_SyncProgress.sql): joined progress, config, publication, connections, filter, derived `Status`, effective `IsActive`, and throughput metrics.

### Triggers

- [`z.TRI_SyncProgress`](../modules/1050%20Triggers/z.TRI_SyncProgress.sql): inserts into `z.SyncHistory` on successful runs with `TotalRows > 0`.
- [`z.TRI_v_SyncProgress`](../modules/1050%20Triggers/z.TRI_v_SyncProgress.sql): `INSTEAD OF UPDATE, DELETE` trigger forwarding `IsActive` updates to `z.SyncConfig` and deletes to `z.SyncProgress`.

### Procedures

- [`z.usp_CreateSyncConfig`](../modules/1070%20Procedures/z.usp_CreateSyncConfig.sql): upserts `z.SyncConfig` and reconciles all 12 optional `@<Side><Event>Script` rows in `z.SyncConfigEvent`; `@ClearProgress` (`0` preserve, `1` clear, `2` clear on change) removes `z.SyncProgress`/`z.SyncHistory`.
- [`z.usp_CreateSyncPublisher`](../modules/1070%20Procedures/z.usp_CreateSyncPublisher.sql): creates or retrieves a `z.SyncPublication` row (returns existing `PublicationID` unchanged if the name exists).
- [`z.usp_DataInitialization_SyncConnection`](../modules/1070%20Procedures/z.usp_DataInitialization_SyncConnection.sql): seeds missing `ConnectionID = 1` (`local`) row.
- [`z.usp_DataInitialization_SyncFilter`](../modules/1070%20Procedures/z.usp_DataInitialization_SyncFilter.sql): seeds missing built-in filter rows (`1`–`10`).
- [`z.usp_SyncCopy`](../modules/1070%20Procedures/z.usp_SyncCopy.sql): runs lifecycle scripts, sets/restores `SESSION_CONTEXT(N'z.Sync.IsInitializationCompleted')`, resolves source columns via `sys.dm_exec_describe_first_result_set`, and copies via API cursor (`@BatchSize > 0`) or single batch (`@BatchSize <= 0`).
- [`z.usp_SyncDeployTarget`](../modules/1070%20Procedures/z.usp_SyncDeployTarget.sql): executes stored `z.SyncSubscriptionInitializationScript` rows in order for a `@ConfigID`, `@ConfigName`, or active configs in a `@PublicationID`, retaining the scripts afterward.
- [`z.usp_SyncDisableChangeDataCapture`](../modules/1070%20Procedures/z.usp_SyncDisableChangeDataCapture.sql): disables CDC on a table (`@CaptureInstancePrefix = N'SchemaZSync'`; `null` disables `'all'`, `@SQL` output, `@ExecuteSQL = 1`).
- [`z.usp_SyncDisableChangeDataCaptureOnDB`](../modules/1070%20Procedures/z.usp_SyncDisableChangeDataCaptureOnDB.sql): stops CDC capture jobs and disables CDC on a database (supports Amazon RDS, retries error `22831`, `@SQL` output, `@ExecuteSQL = 1`).
- [`z.usp_SyncDisableChangeTracking`](../modules/1070%20Procedures/z.usp_SyncDisableChangeTracking.sql): disables Change Tracking on a table (`@SQL` output, `@ExecuteSQL = 1`).
- [`z.usp_SyncDisableChangeTrackingOnDB`](../modules/1070%20Procedures/z.usp_SyncDisableChangeTrackingOnDB.sql): disables Change Tracking on all tracked tables and the database (`@SQL` output, `@ExecuteSQL = 1`).
- [`z.usp_SyncEnableChangeDataCapture`](../modules/1070%20Procedures/z.usp_SyncEnableChangeDataCapture.sql): enables CDC on the database and table (`@CaptureInstancePrefix = N'SchemaZSync'`, optional `@ColumnList` / `@IndexName`, `@ExecuteSQL = 1`).
- [`z.usp_SyncEnableChangeDataCaptureOnDB`](../modules/1070%20Procedures/z.usp_SyncEnableChangeDataCaptureOnDB.sql): enables CDC on a database (`@RetentionDays = 15`, supports Amazon RDS) and configures capture/cleanup jobs (serialized with a session applock; skipped when transactional replication articles exist).
- [`z.usp_SyncEnableChangeTracking`](../modules/1070%20Procedures/z.usp_SyncEnableChangeTracking.sql): enables Change Tracking on the database and table (`@ExecuteSQL = 1`).
- [`z.usp_SyncEnableChangeTrackingOnDB`](../modules/1070%20Procedures/z.usp_SyncEnableChangeTrackingOnDB.sql): enables Change Tracking on a database (`@ExecuteSQL = 1`; throws inside an active transaction when CT is off).
- [`z.usp_SyncEvaluateFilter`](../modules/1070%20Procedures/z.usp_SyncEvaluateFilter.sql): runs a config's `z.SyncFilter.Script` on the same-instance source DB and returns updated `@Param1`–`@Param6` and `@IsInitializationCompleted`.
- [`z.usp_SyncExecuteSQL`](../modules/1070%20Procedures/z.usp_SyncExecuteSQL.sql): executes dynamic SQL in the current or a named same-instance database via `sys.sp_executesql`.
- [`z.usp_SyncExecuteSQLWithOutput`](../modules/1070%20Procedures/z.usp_SyncExecuteSQLWithOutput.sql): executes dynamic SQL in the current or a named same-instance database returning up to two `nvarchar(max)` outputs (`@Output1`, `@Output2`).
- [`z.usp_SyncGenerateConfig`](../modules/1070%20Procedures/z.usp_SyncGenerateConfig.sql): generates/updates a `z.SyncConfig` row (`RowVersion`, `ChangeTracking`, `ChangeDataCapture`, or `Snapshot`, preserving custom `BatchSize`) and refreshes the 4 target scripts in `z.SyncSubscriptionInitializationScript` when `@GenerateInitializationScript = 1`. `RowVersion` requires an enabled, unfiltered rowstore index led by a `timestamp`/`rowversion` column (`forceseek` + `DISABLE_OPTIMIZED_NESTED_LOOP`); CT and CDC order by `ct.sys_change_version, ___IsDeleted___ desc` and `a0.__$start_lsn, ___IsDeleted___ desc`. Supports `@AlternatePrimaryKey`, `@TargetTableName`, and `@UseVarcharDateTime`.
- [`z.usp_SyncGenerateScripts`](../modules/1070%20Procedures/z.usp_SyncGenerateScripts.sql): outputs 4 additive, idempotent target DDL scripts (`@CreateSchema`, `@CreateTable`, `@CreateInterface`, `@CreateTrigger`) without executing them, preserving source names or applying `z.fn_GetExpectedName` when `@TargetTableName` differs; supports `@AlternatePrimaryKey` and `@UseVarcharDateTime`.
- [`z.usp_SyncGetTableSchema`](../modules/1070%20Procedures/z.usp_SyncGetTableSchema.sql): returns column and leading-index metadata (`IsTimestamp`, `IsLeadingIndexKey`, `LeadingIndexName`) for a same-instance table.
- [`z.usp_SyncOne`](../modules/1070%20Procedures/z.usp_SyncOne.sql): runs a same-instance Sync config end-to-end with semaphore locking, CT/CDC enablement, filter evaluation, target deployment, copy, and progress/error recording (`@RaiseError = 1`).
- [`z.usp_UpdateSyncProgress`](../modules/1070%20Procedures/z.usp_UpdateSyncProgress.sql): upserts `z.SyncProgress` for start, batch counters, completion watermarks, and errors.
