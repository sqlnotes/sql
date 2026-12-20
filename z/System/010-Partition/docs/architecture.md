# Architecture and troubleshooting

[Partition](readme.md) · [Usage and previews](usage.md) · [Partition reference](reference/readme.md)

Partition maintenance operates at the **partition function** level: one policy in [z.PartitionedTableDataRetention](reference/z.PartitionedTableDataRetention.md) governs every partition scheme, table, and index bound to that function. Plans are generated from catalog metadata as self-contained atomic T-SQL actions, previewed without side effects, and executed one committed action at a time under a per-function semaphore lock.

## Shared storage and policy metadata

- **System-owned generic partitions**: System baseline ([SchemaZPartitionGeneric.sql](../../baseline/2010%20Partitions/SchemaZPartitionGeneric.sql)) defines `PF_SchemaZPartitionGeneric` / `PS_SchemaZPartitionGeneric` (`bigint` datetime-encoded System IDs, `RANGE LEFT`) and `PF_SchemaZPartitionGenericDateTime` / `PS_SchemaZPartitionGenericDateTime` (`datetime`, `RANGE RIGHT`). Both start with zero boundaries on `[Default]`, and baseline guards preserve existing definitions.
- **Policy table**: [z.PartitionedTableDataRetention](reference/z.PartitionedTableDataRetention.md) stores one row per `PartitionFunctionName`. [z.usp_DataInitialization_PartitionedTableDataRetention](reference/z.usp_DataInitialization_PartitionedTableDataRetention.md) inserts missing rows for the two shared System functions without overwriting customized policies.
- **System helpers**: Partition relies on System period and ID helpers (`z.fn_GetPeriodStart`, `z.fn_GenerateZSequenceID`, `z.fn_SqlVariantToDateTime`, `z.fn_FormatSqlVariantLiteral`, `z.fn_ResolveDatabaseName`), Semaphore locks (`z.usp_AcquireSemaphore`, `z.usp_ReleaseSemaphore`), and `z.usp_CopyTableSchema`.

## Forward maintenance and populated-tail recovery

Automatic maintenance uses UTC (`getutcdate()`) and adds only future period boundaries strictly greater than the current maximum boundary (`ForwardedPartitionCount = 3` in October adds November, December, and January). It never backfills missed historical periods into an existing populated catch-all partition.

When future boundaries are needed, `ExtendBoundaries` protects any rows already sitting in the tail partition (`fanout`) by switching the tail out to temporary `<Table>_Partition_SplitHold` tables before splitting:

```mermaid
flowchart LR
    Start["ExtendBoundaries (one atomic transaction)"] --> CopyHold["For each table: copy tail partition schema to {Table}_Partition_SplitHold"]
    CopyHold --> SwitchOut["SWITCH tail partition (fanout) to _Partition_SplitHold"]
    SwitchOut --> LeftCheck{"RANGE LEFT?"}
    LeftCheck -- "Yes" --> LeftFG["First split: NEXT USED = original tail filegroup; later splits: policy filegroup"]
    LeftCheck -- "No (RIGHT)" --> RightFG["All splits: NEXT USED = policy filegroup"]
    LeftFG --> Split["Execute guarded SPLIT RANGE for each new future boundary"]
    RightFG --> Split
    Split --> HasRows{"Held rows exist?"}
    HasRows -- "Yes" --> CheckRange["Add trusted range CHECK constraint on _Partition_SplitHold"]
    CheckRange --> CheckTrust["Match or temporarily revalidate table CHECK constraints (retry on error 8604)"]
    CheckTrust --> SwitchBack["SWITCH _Partition_SplitHold back to partition fanout"]
    SwitchBack --> DropHold["DROP _Partition_SplitHold"]
    HasRows -- "No" --> DropHold
    DropHold --> Commit["COMMIT (or ROLLBACK all tables if rows exceed new range)"]
```

- All held rows must fit within the newly bounded destination range (`RANGE LEFT` excludes lower bound and includes upper; `RANGE RIGHT` includes lower bound and excludes upper). Future-dated rows outside that range fail the range `CHECK` constraint and roll back the entire action rather than redistributing rows.
- For `RANGE LEFT`, SQL Server places the new left segment on the `NEXT USED` filegroup, so the first recovery split preserves each scheme's original tail filegroup to guarantee metadata-only switch-back; subsequent splits use `NextPartitionFileGroup`.

## Retention switch-out, archive/drop, and `RANGE RIGHT` merge

When `PartitionsToKeep >= 0`, `ExpireBoundary` processes each boundary at or before the cutoff (`current UTC period start - PartitionsToKeep * Interval`) in descending `boundary_id` order, one atomic transaction per boundary across all affected tables:

```mermaid
flowchart TD
    Start["ExpireBoundary (one atomic transaction per boundary)"] --> CopyExp["For each table: copy partition boundary_id schema to {Table}_Partition_YYYYMMDD[_HHMM]"]
    CopyExp --> SwitchExp["SWITCH partition boundary_id to expired target table"]
    SwitchExp --> Dir{"Range direction?"}
    Dir -- "RANGE LEFT" --> MergeLeft["ALTER PARTITION FUNCTION ... MERGE RANGE"]
    Dir -- "RANGE RIGHT" --> CopyMerge["Copy partition boundary_id + 1 schema to <Table>_Partition_MergeHold"]
    CopyMerge --> SwitchMergeOut["SWITCH retained upper partition to _Partition_MergeHold"]
    SwitchMergeOut --> MergeRight["ALTER PARTITION FUNCTION ... MERGE RANGE"]
    MergeRight --> RebuildComp["Rebuild empty destination partition per-index compression"]
    RebuildComp --> SwitchMergeIn["Validate range/CHECK constraints, SWITCH _Partition_MergeHold back, DROP _Partition_MergeHold"]
    MergeLeft --> Archive{"ArchivedSwappedPartitions?"}
    SwitchMergeIn --> Archive
    Archive -- "0 (drop)" --> DropExp["DROP expired target tables (permanent delete)"]
    Archive -- "1 (keep)" --> KeepExp["Retain same-schema target tables"]
    DropExp --> Commit["COMMIT"]
    KeepExp --> Commit
```

- **Compression preservation**: `z.usp_CopyTableSchema` receives the exact source `@PartitionNumber` with no placement or compression override, preserving each aligned index's selected-partition filegroup and compression independently. On `RANGE RIGHT`, switching the retained upper partition aside into `_Partition_MergeHold` allows merging empty neighbors and restoring the empty destination's per-index compression before switching retained rows back.
- **CHECK constraint preservation**: On both `_Partition_SplitHold` and `_Partition_MergeHold` switch-back, matching trusted CHECK constraints are added to the holding table so switch-back avoids full-table scans where possible. If the table already has untrusted CHECK constraints or SQL Server raises comparison error `8604`, the action replays inside its transaction, temporarily disables enabled CHECK constraints under the table schema lock, switches rows back, and restores each constraint's exact original trusted, untrusted, or disabled state.

## Standalone atomic partition rename (`z.usp_RenamePartition`)

[z.usp_RenamePartition](reference/z.usp_RenamePartition.md) uses metadata-only `ALTER TABLE ... SWITCH` inside a caller-managed transaction (`SAVE TRANSACTION z_usp_RenamePartition`) and chooses between 1-hop and 2-hop execution based on name collision under the target database's collation:

```mermaid
flowchart TD
    Start["z.usp_RenamePartition (active caller transaction)"] --> Lock["Acquire exclusive tx applock z.usp_RenamePartition and lock tables in object_id order"]
    Lock --> Collide{"Target PF or PS collides with source name?"}
    Collide -- "No (1-hop: e.g., new PF + new PS, or new PS only)" --> H1Create["Create new PF/PS and drop deduplicated FKs"]
    H1Create --> H1Stage["Create staging tables on new PS (exact columns, indexes, per-partition compression)"]
    H1Stage --> H1Switch["SWITCH partitions 1..fanout, DROP source tables, sp_rename staging tables and PK/UQ"]
    H1Switch --> H1Drop["DROP old PS/PF"]
    Collide -- "Yes (2-hop: e.g., keep PS name while renaming PF, or case-only rename)" --> H2Temp["Create temp PF/PS, drop deduplicated FKs, create temp tables"]
    H2Temp --> H2Out["SWITCH partitions 1..fanout to temp tables, DROP source tables and old PS/PF"]
    H2Out --> H2Final["Create final PF/PS and final tables directly under original names"]
    H2Final --> H2Back["SWITCH partitions 1..fanout back to final tables, DROP temp tables and temp PS/PF"]
    H1Drop --> Restore["Restore defaults, CHECKs, FKs, ownership, permissions, DML triggers, and DBCC CHECKIDENT"]
    H2Back --> Restore
```

## Concurrency, transactions, and locking

| Operation | Caller transaction (`@ShowPlan = 0`) | Lock mechanism | Deadlock priority | Preview (`@ShowPlan = 1`) |
| --- | --- | --- | --- | --- |
| `z.usp_CreatePartitionForDateRange` | Prohibited (`@@trancount = 0`, `IMPLICIT_TRANSACTIONS OFF`) | Session semaphore `SchemaZ.Partition:<FunctionName>` (`@LockTimeout = 0`) | `HIGH` | Read-only; no lock; allows caller tx |
| `z.usp_ForcePartitionRetentionPolicy` | Prohibited (`@@trancount = 0`, `IMPLICIT_TRANSACTIONS OFF`) | Session semaphore `SchemaZ.Partition:<FunctionName>` (`@LockTimeout = 0`) | `HIGH` | Read-only; no lock; allows caller tx |
| `z.usp_RenamePartition` | Required (`@@trancount > 0`, savepoint `z_usp_RenamePartition`) | Transaction applock `z.usp_RenamePartition` + deterministic table locks | Caller's | Read-only; no lock; no tx required |
| `z.usp_CopyPartitionFunction` / `Scheme` | Optional (each statement executes independently) | None | Caller's | Read-only (`1` result + JSON, `2` JSON only) |

- **Regeneration and failure isolation**: `z.usp_ForcePartitionRetentionPolicy` regenerates its plan from committed metadata after every committed action and verifies `sys.partition_functions.fanout` changed. Failures stop processing for the failing partition function without rolling back earlier committed actions, continue to remaining configured functions, and raise a combined `50001` error at the end.
- **No blocker-killing service**: Competing sessions receive a lock error immediately; maintenance never kills blocking sessions. Manual DDL outside these procedures still requires external coordination.
- **Agent scheduling**: System root post calls `z.usp_CreateAllServiceJobs` to create or reconcile the hourly general-maintenance Agent job (new jobs enabled; existing enabled state preserved), which requires SQL Agent/`msdb` job and schedule permissions during installation.

## Operational limits and troubleshooting

Use `@ShowPlan = 1` alongside the reported SQL Server error to identify the affected partition function, action, and tables. Remember that a failed action does not undo earlier actions that already committed.

### Invalid policies

- `PartitionRangeTypeInterval` must be positive (`> 0`), `ForwardedPartitionCount >= 0`, `PartitionsToKeep >= -1` (`-1` disables expiration; `0` retains the current-period cutoff), and `ArchivedSwappedPartitions` must be `0` or `1` (never `NULL`).
- Supported `PartitionRangeType` values are `'Minute'`, `'Hourly'`, `'Daily'`, `'Weekly'`, `'Monthly'`, and `'Yearly'`. `Weekly` always starts Monday in UTC regardless of `DATEFIRST`.
- `date` partition keys cannot represent sub-day boundaries; `Hourly` and `Minute` policies are rejected for `date` keys.
- Keep date and interval products within SQL Server `dateadd` and partition key type ranges.

### Existing target or holding tables

- Switch-out targets (`<Table>_Partition_YYYYMMDD[_HHMM]`), split holders (`<Table>_Partition_SplitHold`), and `RANGE RIGHT` merge holders (`<Table>_Partition_MergeHold`) must **not** already exist, even if empty. Maintenance fails rather than overwriting or dropping pre-existing tables.
- Target names must fit SQL Server identifier limits (`<= 128` characters for the table name, `<= 256` characters for the quoted `schema.table` name).
- With `ArchivedSwappedPartitions = 1`, multiple expired boundaries that map to the same suffix at the configured precision (for example, two intra-day boundaries under a `Daily` policy) are rejected to prevent target name collisions.

### Populated catch-all and missed periods

- Missed periods remain combined in the existing catch-all partition; maintenance does not backfill historical boundaries or redistribute rows.
- During `ExtendBoundaries`, all rows held in `_Partition_SplitHold` must fit the first newly bounded partition. Future-dated rows outside that range cause the transaction to roll back cleanly.

### Switch failures, alignment, and `RANGE RIGHT` filegroups

- Every index on every table sharing the managed partition function must be partition-aligned on that same function and partition column; index-only consumers whose base table uses a different partition function are rejected.
- `z.usp_CopyTableSchema` preserves each index's selected-partition filegroup and compression, as well as table/index/default definitions, but does not copy foreign keys or CHECK constraints. Unsupported table features, foreign keys, or SQL Server `SWITCH` restrictions will reject the action or roll back the transaction.
- **CHECK constraint revalidation cost**: Tables with untrusted CHECK constraints (or hitting error `8604`) require constraint revalidation during recovery or `RANGE RIGHT` expiration, which can scan the source table while schema locks (`Sch-M`) are held.
- **`RANGE RIGHT` adjacent filegroup mismatch**: If `RANGE RIGHT` expiration fails, check for an existing `_Partition_MergeHold` table and compare the destination filegroups of adjacent partitions (`boundary_id` and `boundary_id + 1`) for every index. Different filegroups require physical data movement on merge and are rejected before DDL runs.

### Transactions, locking, and preview vs. execution

- Execute `z.usp_ForcePartitionRetentionPolicy` and `z.usp_CreatePartitionForDateRange` with `@@trancount = 0` and `IMPLICIT_TRANSACTIONS OFF`. Calling them inside an active transaction triggers an error under `SET XACT_ABORT ON`, making that caller transaction uncommittable if caught.
- Preview (`@ShowPlan = 1`) is a point-in-time snapshot that does not acquire locks or reserve a plan for later execution; execution always builds a fresh plan under its lock.
- Re-running installation or `z.usp_DataInitialization_PartitionedTableDataRetention` preserves customized policies and never resets them back to shipped defaults.
