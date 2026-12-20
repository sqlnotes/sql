# Architecture and limitations

[Sync](readme.md) · [Usage and ETL patterns](usage.md) · [Framework reference](reference/readme.md)

Sync separates **ETL metadata** (connections, publications, configs, filters, lifecycle hooks, target DDL, and progress) from **execution**. Today, the SQL runtime (`z.usp_SyncOne` and `z.usp_SyncPublication`) executes transfers directly inside one SQL Server instance. The same schema is built so that an upcoming external Sync application can execute transfers across separate SQL Server instances without changing your configs or progress tables.

## Two-phase execution topology

```mermaid
flowchart TB
    subgraph Phase1["Phase 1: Same-instance SQL runtime (available now)"]
        direction TB
        P1Caller["SQL Agent job or T-SQL caller"] --> P1One["z.usp_SyncOne"]
        P1One --> P1Meta["Sync metadata DB (Controller)"]
        P1One --> P1Src["Source DB (same SQL Server instance)"]
        P1One --> P1Tgt["Target DB (same SQL Server instance)"]
    end

    subgraph Phase2["Phase 2: Cross-server external app (planned)"]
        direction TB
        P2App["External Sync application"] --> P2Meta["Controller Server (Sync metadata and progress DB)"]
        P2App --> P2Src["Remote Source Server (ConnectionString + Source isolation)"]
        P2App --> P2Tgt["Remote Target Server (ConnectionString + Target hooks)"]
    end

    P1Meta -. "Same tables, filters, events, and progress API" .-> P2Meta
```

- **Phase 1 (available now)**: `z.usp_SyncOne` runs inside the Sync metadata database and copies data within the same database (`ConnectionID = 1`, `local`) or between databases on the same SQL Server instance (`ConnectionString is null`, `DatabaseName` set). `z.usp_SyncPublication` orchestrates `z.usp_SyncOne` across all active configs of a publication in one pass (ignoring `SyncIntervalInSecond`, preventing overlapping runs via `z.SyncPublication:<PublicationID>`, and running separate `Init` and `Incr` `010-Jobs` WorkerPool groups capped at `MaxInitializationTasks` and `MaxIncrementalTasks`). Linked servers are never used; both procedures raise error `50000` if either endpoint specifies a `ConnectionString`.
- **Phase 2 (planned)**: Once the external Sync application is available, it will read the same `z.SyncConnection`, `z.SyncPublication`, `z.SyncConfig`, `z.SyncConfigEvent`, `z.SyncFilter`, and `z.SyncSubscriptionInitializationScript` tables and write progress through `z.usp_UpdateSyncProgress`. That enables cross-server synchronization across up to three independent SQL Server instances (`Controller`, `Source`, and `Target`).

## Metadata and state data model

```mermaid
erDiagram
    z_SyncConnection ||--o{ z_SyncPublication : "SourceConnectionID"
    z_SyncConnection ||--o{ z_SyncPublication : "TargetConnectionID"
    z_SyncPublication ||--o{ z_SyncConfig : "PublicationID"
    z_SyncFilter ||--o{ z_SyncConfig : "FilterID"
    z_SyncConfig ||--o{ z_SyncConfigEvent : "ConfigID"
    z_SyncPublication ||--o{ z_SyncSubscriptionInitializationScript : "PublicationID"
    z_SyncConfig ||--o{ z_SyncSubscriptionInitializationScript : "ConfigID"
    z_SyncConfig ||--o| z_SyncProgress : "ConfigID"
    z_SyncConfig ||--o{ z_SyncHistory : "ConfigID (logical)"

    z_SyncConnection {
        int ConnectionID PK
        nvarchar Name UK
        nvarchar ConnectionString
        sysname DatabaseName
        bit IsActive
    }
    z_SyncPublication {
        int PublicationID PK
        nvarchar Name UK
        int SourceConnectionID FK
        varchar SourceTransactionIsolationLevel
        int TargetConnectionID FK
        int MaxInitializationTasks
        int MaxIncrementalTasks
        int SyncIntervalInSecond
        bit IsActive
    }
    z_SyncFilter {
        int FilterID PK
        nvarchar Name UK
        nvarchar Script
    }
    z_SyncConfig {
        int ConfigID PK
        int PublicationID FK
        nvarchar Name UK
        nvarchar InitializationScript
        int FilterID FK
        nvarchar FilteredScript
        sql_variant Param1
        sql_variant Param2
        nvarchar TargetObject
        int BatchSize
        int InitDeltaIntervalInSecond
        bit IsActive
    }
    z_SyncConfigEvent {
        int ConfigID PK,FK
        varchar ExecutionSide PK
        varchar EventType PK
        nvarchar Script
    }
    z_SyncSubscriptionInitializationScript {
        int PublicationID PK,FK
        int ConfigID PK,FK
        int ScriptOrder PK
        nvarchar Script
    }
    z_SyncProgress {
        int ConfigID PK,FK
        sql_variant Param3
        sql_variant Param4
        sql_variant Param5
        sql_variant Param6
        bit IsInitializationCompleted
        bigint TotalRows
        int BatchCount
        datetime2 StartDate
        datetime2 EndDate
        bigint SyncHistoryID
        nvarchar CurrentError
        int ErrorCount
    }
    z_SyncHistory {
        bigint SyncHistoryID PK
        int ConfigID
        sql_variant Param3
        sql_variant Param4
        sql_variant Param5
        sql_variant Param6
        bigint TotalRows
        int BatchCount
        datetime2 StartDate
        datetime2 EndDate
    }
```

- **Sequences**: `z.SeqSyncConfig` and `z.SeqSyncPublication` allocate positive `int` IDs (`1`–`2147483647`, no cycle). `z.SyncHistory.SyncHistoryID` uses the shared time-prefixed [`z.SeqGeneralID`](../../docs/reference/catalog.md#zseqgeneralid) formula on `PS_SchemaZPartitionGeneric` with row compression so `010-Partition` manages boundaries and retention.
- **Connections (`z.SyncConnection`)**: `ConnectionID = 1` (`local`) is reserved for the Sync configuration database (`ConnectionString is null` and `DatabaseName is null`). Non-local rows (`ConnectionID <> 1`) must set `DatabaseName` (same-instance DB), `ConnectionString` (remote server for Phase 2), or both (remote server with database override).

| `ConnectionString` | `DatabaseName` | Resolved endpoint | Phase 1 (`z.usp_SyncOne`) | Phase 2 (External App) |
| --- | --- | --- | --- | --- |
| `NULL` | `NULL` | Sync configuration DB (`ConnectionID = 1`) | Supported | Supported |
| `NULL` | Set | Named DB on the same SQL Server instance | Supported | Supported |
| Set | `NULL` | Database in connection string or login default | Rejected (error `50000`) | Supported |
| Set | Set | Named database on the remote server | Rejected (error `50000`) | Supported |

## End-to-end execution flow (`z.usp_SyncOne`)

```mermaid
sequenceDiagram
    participant C as Caller
    participant O as z.usp_SyncOne
    participant S as System Semaphore
    participant P as z.usp_UpdateSyncProgress
    participant F as z.usp_SyncEvaluateFilter
    participant D as z.usp_SyncDeployTarget
    participant X as z.usp_SyncCopy
    participant H as z.TRI_SyncProgress / z.SyncHistory

    C->>O: Exec z.usp_SyncOne (@ConfigID or @ConfigName)
    O->>O: Reject ambient transaction and remote ConnectionString
    O->>S: Acquire Session semaphore "z.Sync:<ConfigID>" (Timeout 0)
    alt Already running
        S-->>O: Slot < 1
        O-->>C: Print message and return cleanly
    else Permit granted
        S-->>O: Slot acquired
        O->>O: Set transaction isolation level from publication
        O->>P: Record StartDate and Session IDs
        O->>O: Auto-enable CT or CDC on source when needed
        O->>F: Run z.SyncFilter.Script on Source DB
        F-->>O: Updated @Param1-@Param6 and @IsInitializationCompleted
        alt Incomplete init with saved Param4 and interleave eligible
            O->>D: Execute stored target DDL in ScriptOrder
            O->>X: Restart init cursor (keeping saved Param3-Param6) with periodic deltas
        else Standard init or incremental run
            opt @IsInitializationCompleted = 0
                O->>D: Execute stored target DDL in ScriptOrder
                opt Interleave eligible and @Param4 is not null
                    O->>P: Checkpoint initial @Param3-@Param6 (@SaveParameters = 1)
                end
            end
            O->>X: Copy batches with lifecycle hooks, SESSION_CONTEXT, and optional interleaved deltas
        end
        X-->>O: Final @Param1-@Param6 and @IsInitializationCompleted
        O->>P: Save watermarks, EndDate, and IsInitializationCompleted
        P->>H: Insert z.SyncHistory row if succeeded and TotalRows > 0
        opt Completed initialization (non-Snapshot, FilteredScript present)
            O->>P: Record trailing delta StartDate
            O->>F: Evaluate filter as delta from saved checkpoint
            alt Filter evaluates in delta mode
                O->>X: Copy FilteredScript batches with lifecycle hooks
                O->>P: Save delta watermarks and EndDate
                P->>H: Insert 2nd z.SyncHistory row if trailing delta delivered rows
            else Filter skips delta
                O->>P: Close run with EndDate (preserving init watermarks)
            end
        end
        O->>S: Release Session semaphore (best-effort)
        O-->>C: Return
    end
```

On any error inside the `try` block outside a caller transaction (`@@trancount = 0`), `z.usp_SyncOne` rolls back any open transaction, resets its isolation level to `read committed`, records the error via `z.usp_UpdateSyncProgress` (preserving prior watermarks), releases the `'Session'` semaphore, and rethrows when `@RaiseError = 1`. Inside an active caller transaction (`@@trancount > 0`), it rolls back only to an internal savepoint when `xact_state() = 1` (never rolling back the caller's outer transaction or modifying its isolation level), records the error when `@RaiseError = 0` and `xact_state() = 1`, and rethrows when `@RaiseError = 1` or `xact_state() = -1`.

## Copy pipeline and lifecycle hooks (`z.usp_SyncCopy`)

`z.SyncConfigEvent` supports up to 12 optional scripts keyed by `(ConfigID, ExecutionSide, EventType)` across `Controller` (Sync metadata DB), `Source`, and `Target`. Hooks run in symmetric nested order around extraction and delivery:

```mermaid
flowchart LR
    PreExec["PreExecution: Controller -> Source -> Target"] --> Describe["Describe source columns (dm_exec_describe_first_result_set)"]
    Describe --> SetCtx["Set SESSION_CONTEXT z.Sync.IsInitializationCompleted"]
    SetCtx --> PreBatch["PreBatch: Controller -> Source -> Target"]
    PreBatch --> Fetch["Read rows: API cursor (BatchSize > 0) or single batch (BatchSize <= 0)"]
    Fetch --> Insert["Insert batch into TargetObject (matched by column name)"]
    Insert --> HasRows{"Batch delivered rows?"}
    HasRows -- "Yes (rowcount > 0)" --> PostBatch["PostBatch: Target -> Source -> Controller"]
    PostBatch --> UpdateBatch["Update BatchCount / TotalRows"]
    UpdateBatch --> MoreRows{"More cursor rows?"}
    MoreRows -- "Yes" --> PreBatch
    MoreRows -- "No" --> PostExec["PostExecution: Target -> Source -> Controller"]
    HasRows -- "No (0 rows)" --> PostExec
    PostExec --> FlipInit["If Controller PostExecution is NULL and init=0, set init=1"]
    FlipInit --> RestoreCtx["Restore prior SESSION_CONTEXT"]
```

Key mechanics inside `z.usp_SyncCopy`:

- **Column resolution**: After `PreExecution`, `sys.dm_exec_describe_first_result_set` validates the source script in the source database context. Metadata errors, zero columns, unnamed columns, and case-insensitive duplicate column names are rejected before any insert runs.
- **Batching**: `BatchSize > 0` (default `1500`) uses a `FAST_FORWARD | PARAMETERIZED_STMT | AUTO_CLOSE` read-only API cursor and checks `@FetchStatus` bit `16` so `IGNORE_DUP_KEY = ON` targets cannot cause premature exit. `BatchSize <= 0` executes the source script directly in a single batch.
- **PreBatch and PostBatch semantics**: In cursor mode, `PreBatch` runs before each fetch, including the final zero-row fetch; `PostBatch` runs only when the batch inserts one or more rows (`@@rowcount > 0`).
- **Initialization handoff**: When `Controller` `PostExecution` is `NULL` and `@IsInitializationCompleted = 0`, `z.usp_SyncCopy` automatically sets `@IsInitializationCompleted = 1` on completion. When `Controller` `PostExecution` is configured, that script owns `@IsInitializationCompleted`—allowing chunked, multi-run historical loads.
- **Initialization and trailing delta (`InitDeltaIntervalInSecond`)**:
  - **Default (`0`, serialized)**: After a non-`Snapshot` initialization finishes, `z.usp_SyncOne` persists `IsInitializationCompleted = 1` (writing `z.SyncHistory` if rows were copied) and immediately runs a trailing delta pass (`FilteredScript`, writing a second `z.SyncHistory` row if changes occurred during initialization).
  - **Opt-in (`> 0`, interleaved)**: When `InitDeltaIntervalInSecond > 0` (with non-null `InitializationScript`, `BatchSize > 0`, and non-`Snapshot` filter), `z.usp_SyncOne` checkpoints the initial `Param4` before copying and `z.usp_SyncCopy` pauses *between* initialization batches while the cursor remains open (not after EOF) whenever the interval elapses to run a nested delta pass (`@EvaluateAsDelta = 1`, `@RunExecutionEvents = 0`), checkpoint `Param3`–`Param6` while `Status` stays `Running`, and propagate delta outputs (including explicit `NULL`s) back to the outer state. On retry after an interrupted interleaved init (`IsInitializationCompleted = 0` with saved `Param4`), `z.usp_SyncOne` still evaluates the filter for `@Param1`/`@Param2` while preserving the saved `Param3`–`Param6` checkpoint.
  - **Caveats**:
    - Because target DDL is additive (never drops or truncates), clear the target table (`TRUNCATE TABLE`, or `DELETE` when foreign keys prevent truncate) before starting or retrying a fresh non-chunked initialization so rows deleted at the source after a partial prior attempt cannot remain orphaned.
    - Enable `InitDeltaIntervalInSecond > 0` only when the workload is append-only/non-conflicting or `InitializationScript` uses a live, non-materializing scan—materialized queries (`DISTINCT`, `GROUP BY`, unindexed `ORDER BY`, spools) or `snapshot` isolation can replay stale rows after an interleaved delta advances the watermark.
    - Built-in `ChangeTracking` and `ChangeDataCapture` filters clamp expired watermarks without raising an error; monitoring retention and deciding when to re-initialize remain the caller's responsibility.
- **Trigger context**: `z.usp_SyncCopy` sets `SESSION_CONTEXT(N'z.Sync.IsInitializationCompleted')` (`0` = init, `1` = delta) for the copy, refreshes it after `PreBatch` scripts if configured, and restores any previous value in `catch` and on normal exit. Phase 2 external clients can set the same key on their target connection.

## Choosing an ETL and delivery strategy

```mermaid
flowchart TD
    Start["Need to synchronize data"] --> SrcKind{"Source change detection?"}
    SrcKind -- "PK table, need deletes, low overhead" --> CT["ChangeTracking (FilterID 2)"]
    SrcKind -- "Need full row history or non-PK / audit capture" --> CDC["ChangeDataCapture (FilterID 3)"]
    SrcKind -- "Table has indexed rowversion column, no hard deletes" --> RV["RowVersion (FilterID 1)"]
    SrcKind -- "Append-only / monotonic ID (with optional overlap)" --> ID["Identity (5) or IdentityBack1000Rows (6)"]
    SrcKind -- "Timestamp / updated-at column" --> Field["Field (7) or Back5MinuteForward1Hour (10)"]
    SrcKind -- "Small lookup or full reload every run" --> Snap["Snapshot (4)"]
    SrcKind -- "Custom query / external trigger / rolling window" --> Custom["RealTime (8) or custom z.SyncFilter row"]

    CT --> TgtKind{"Target delivery style?"}
    CDC --> TgtKind
    RV --> TgtKind
    ID --> TgtKind
    Field --> TgtKind
    Snap --> TgtKind
    Custom --> TgtKind

    TgtKind -- "Standard table copy with automatic MERGE" --> Iface["Generated v_<Table>_z_Interface view + INSTEAD OF INSERT trigger"]
    TgtKind -- "Set-based transform, aggregation, or partition switch" --> Stage["Plain staging table + PreBatch / PostBatch hooks"]
    TgtKind -- "Large historical backfill in bounded slices" --> Chunk["InitializationScript + Controller PostExecution loop"]
```

## Progress and initialization lifecycle

```mermaid
stateDiagram-v2
    [*] --> NotStarted : Config created (no z.SyncProgress row)
    NotStarted --> Running : z.usp_SyncOne starts (StartDate set, EndDate NULL)
    Running --> Succeeded : Copy finishes cleanly (EndDate set, ErrorCount = 0)
    Running --> Failed : Error caught (prior Param3-Param6 preserved, ErrorCount + 1)
    Failed --> Running : Next retry starts (EndDate cleared)
    Succeeded --> Running : Next scheduled or manual run

    state Succeeded {
        [*] --> InitPending : IsInitializationCompleted = 0 (Snapshot or chunked init)
        InitPending --> InitComplete : IsInitializationCompleted = 1 (normal completion)
        InitComplete --> InitComplete : Incremental delta runs
    }
```

- **`z.v_SyncProgress`** computes `Status` (`NotStarted`, `Running`, `Failed`, `Succeeded`), bitwise effective `IsActive` (`config & publication & source & target`), and millisecond throughput metrics. Updating `IsActive` through `z.v_SyncProgress` updates `z.SyncConfig.IsActive`; deleting removes only the `z.SyncProgress` row (triggering a fresh initialization on the next run).
- **Failure recovery**: Failed runs leave saved watermarks (`Param3`–`Param6`) and `IsInitializationCompleted` untouched and increment `ErrorCount`. If a trailing delta fails after initialization completes, `IsInitializationCompleted = 1` remains committed so the next execution runs delta-only. The next successful run clears `CurrentError`, `FirstErrorDate`, `CurrentErrorDate`, and `ErrorCount` while retaining `LastError` for troubleshooting.
- **History**: `z.TRI_SyncProgress` appends to `z.SyncHistory` only when a run succeeds and delivers at least one row (`TotalRows > 0`).

## Uniform script parameter contract

All dynamic scripts (`z.SyncFilter.Script`, `InitializationScript`, `FilteredScript`, and `z.SyncConfigEvent.Script`) share one parameter contract:

| Parameter(s) | Type | Scope and persistence |
| --- | --- | --- |
| `@ConfigID`, `@PublicationID` | `int` | Read-only inputs to every filter, source, and event script. |
| `@IsInitializationCompleted` | `bit` | `0` = initialization, `1` = incremental. `OUTPUT` in filter and event scripts; persisted to `z.SyncProgress` on success. |
| `@Param1`, `@Param2` | `sql_variant` | Loaded from `z.SyncConfig`. `OUTPUT` in filter and event scripts (in-memory only; never written back to `z.SyncConfig`). |
| `@Param3`–`@Param6` | `sql_variant` | Saved watermark/checkpoint slots in `z.SyncProgress`. `OUTPUT` in filter and event scripts; persisted on success. |
| `@Param1Bigint`–`@Param6Bigint` | `bigint` | Passed to source and event scripts (not filter scripts). Computed via `z.fn_SqlVariantToBigint` for numeric, numeric-string, and `<= 8`-byte binary values (`datetime2`, `uniqueidentifier`, 10-byte CDC LSNs, and non-numeric strings resolve to `NULL`), and recomputed after each event script. |

## Built-in filters (`z.SyncFilter`)

`z.usp_DataInitialization_SyncFilter` seeds ten filters during System post (each executes on the source connection):

| `FilterID` | `Name` | Inputs (`@Param1`, `@Param2`) | Behavior and outputs (`@Param3`–`@Param6`, `@IsInitializationCompleted`) |
| --- | --- | --- | --- |
| `1` | `RowVersion` | — | Tracks `min_active_rowversion() - 1` (`binary(8)`) in `@Param3`/`@Param4`; sets `@Param3 = null` on init. |
| `2` | `ChangeTracking` | `@Param1` = source table | Tracks `change_tracking_current_version()` (`bigint`) in `@Param3`/`@Param4`; clamps `@Param3` to `change_tracking_min_valid_version` without raising an error on incremental runs (monitoring CT retention/truncation is the caller's responsibility). |
| `3` | `ChangeDataCapture` | `@Param1` = source table | Tracks CDC LSNs (`binary(10)`) for `SchemaZSync_<Schema>_<Table>`. On init or null `@Param4`, aligns `@Param4` to `sys.dm_db_log_stats` `log_end_lsn` so lagged capture does not orphan deletes; preserves `@Param4` until `sys.fn_cdc_get_max_lsn()` catches up; clamps `@Param3` to `cdc.change_tables.start_lsn` without raising an error if retention expires (monitoring CDC retention is the caller's responsibility). |
| `4` | `Snapshot` | — | Always sets `@IsInitializationCompleted = 0`. |
| `5` | `Identity` | `@Param1` = source table | Tracks `max($identity)` in `@Param3`/`@Param4`; initializes when `@IsInitializationCompleted = 0` or `@Param4` is null. |
| `6` | `IdentityBack1000Rows` | `@Param1` = source table | Replays up to 1,000 rows at or below the prior identity watermark through the new watermark (`@Param3` is the exclusive lower bound, or `null` at table start). |
| `7` | `Field` | `@Param1` = source table, `@Param2` = column | Tracks `max(<column>)` in `@Param3`/`@Param4`; initializes when `@IsInitializationCompleted = 0` or `@Param4` is null. |
| `8` | `RealTime` | — | Sets `@IsInitializationCompleted = 1` and `@Param4 = sysutcdatetime()`. |
| `9` | `RowVersionAndBigIntDate` | — | Tracks rowversion in `@Param3`/`@Param4` and hourly bigint-encoded date windows in `@Param5`/`@Param6`; resets `@Param3`/`@Param5`/`@Param6` on init. |
| `10` | `Back5MinuteForward1Hour` | `@Param1` = source table, `@Param2` = `datetime2` column | Tracks `max(<column>)` in `@Param3`/`@Param4` and computes `-5 min` / `+1 hour` bounds in `@Param5`/`@Param6`. |

## Concurrency, isolation, and operational limits

- **Per-config serialization and cancellation cleanup**: `z.usp_SyncOne` acquires a non-blocking System semaphore `z.Sync:<ConfigID>` (`@LockTimeout = 0`), using `'Session'` when `@@trancount = 0` or `'Transaction'` when called inside a caller transaction. Overlapping calls for the same config print a message and exit cleanly. Because SQL Server client attention/cancellation aborts T-SQL without running `CATCH`, an open cancelled standalone connection continues holding its session semaphore and `SESSION_CONTEXT` until the connection closes/resets or executes `z.usp_SyncCleanup` on that same session (`z.usp_SyncCleanup` is a silent no-op if called from another session).
- **Caller transactions**: `z.usp_SyncOne` supports both standalone execution (`@@trancount = 0`) and execution inside an active caller transaction (`@@trancount > 0`, using a `'Transaction'` semaphore, inheriting the caller's isolation level, and using an internal `SAVE TRANSACTION` savepoint on error).
- **Source isolation level**: `z.SyncPublication.SourceTransactionIsolationLevel` defaults to `read uncommitted`. In Phase 1 (`z.usp_SyncOne`), it applies at procedure scope across both source and target when `@@trancount = 0` and restores automatically on exit (`z.usp_SyncDeployTarget` switches to `read committed` internally so target DDL succeeds under `snapshot`); inside an active caller transaction, the caller's isolation level is inherited unchanged. In Phase 2, the external app applies it only to its source connection. Using `read uncommitted` can read uncommitted rows that later roll back; using `snapshot` requires `ALLOW_SNAPSHOT_ISOLATION` on participating databases.
- **CDC setup serialization**: `z.usp_SyncEnableChangeDataCaptureOnDB` serializes database-level CDC enablement with a session-scoped application lock so starting the SQL Agent capture job cannot deadlock against uncommitted `msdb` locks.
- **CDC init permission**: Filter `3` (`ChangeDataCapture`) reads `sys.dm_db_log_stats(db_id())`, which requires `VIEW DATABASE STATE` (or `VIEW DATABASE PERFORMANCE STATE` on SQL Server 2022+).
- **Same-physical-table caution**: Generated target DDL is additive and never drops the target table, but callers must still verify that source and destination resolve to different physical tables before running generated configs.
- **Plain-text connection strings**: `z.SyncConnection.ConnectionString` stores connection strings as plain `nvarchar(max)` without built-in encryption. Restrict permissions on `z.SyncConnection` accordingly.
- **Unenforced interval in Phase 1**: `z.SyncPublication.SyncIntervalInSecond` is stored for scheduling metadata but is not enforced by `z.usp_SyncOne` or `z.usp_SyncPublication`.
- **Alternate primary key immutability**: Columns passed to `@AlternatePrimaryKey` must be immutable for the lifetime of a row; updating an alternate key value at the source can cause error `2627` on target `MERGE`.
- **Unique-key conflict deletes**: Opt-in pre-merge `DELETE` helpers in generated `TRI_v_<Table>_z_Interface` triggers can conflict with manually added target foreign keys (`NO ACTION` error `547` or unintended `CASCADE`/`SET NULL`), fire `DELETE` + `INSERT` instead of `UPDATE` on base-table triggers, or create a temporary visibility gap during partial failures. Review before uncommenting.
- **Reserved delete-marker column (`__$IsDeleted`)**: Generated `v_<Table>_z_Interface` views, triggers, and source scripts append a literal `__$IsDeleted` delete-marker column without collision renaming; source tables that already contain a column named `__$IsDeleted` are not supported by generated configs or scripts.
