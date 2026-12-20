# Architecture and limitations

[CopyMoveSwap](readme.md) · [Usage and workflow patterns](usage.md) · [Framework reference](reference/readme.md)

CopyMoveSwap layers five operational workflows on top of `/System` schema-copy primitives, `/System/010-Security` permission/ownership helpers, and `/System/020-Sync` Change Tracking replication—without introducing any new metadata tables.

## Choosing a workflow

```mermaid
flowchart TD
    Start["Need to copy, move, rebuild, or swap SQL Server objects"] --> Scope{"What is the scope?"}
    Scope -- "Whole database on same instance" --> CopyDB["CopyDatabase* (Prepare -> Sync -> Finalize)"]
    Scope -- "Indexed view storage or compression" --> MoveIV["z.usp_MoveIndexedView (DROP_EXISTING = ON)"]
    Scope -- "All supported tables on a filegroup" --> MoveFG["MoveFileGroup* (Prepare -> Sync -> Cutover -> Cleanup)"]
    Scope -- "One or more individual tables" --> Prep{"Replacement table already built and populated?"}
    Prep -- "Yes, single table" --> SwapOne["z.usp_SwapTable (caller transaction)"]
    Prep -- "Yes, multiple related tables" --> SwapMany["z.usp_SwapTables (caller transaction)"]
    Prep -- "No, need online rebuild/relocation" --> MoveTbl["MoveTable* (Prepare -> Sync -> Cutover -> Cleanup)"]
```

## Shared campaign and config lifecycle

`MoveTable*`, `MoveFileGroup*`, and `CopyDatabase*` track per-config lifecycle state in `z.SyncProgress.Param5`:

```mermaid
stateDiagram-v2
    [*] --> Prepared : MoveTablePrepare / MoveFileGroupPrepare / CopyDatabasePrepare
    Prepared --> Prepared : Sync ticks (IsInitializationCompleted 0 -> 1)
    Prepared --> Swapped : MoveTableCutover / MoveFileGroupCutover (IsActive = 0, Param6 = BackupTable)
    Prepared --> Finalized : CopyDatabaseFinalize Phase A (IsActive = 0)
    Prepared --> Cancelled : MoveTableCleanup / MoveFileGroupCleanup / CopyDatabaseCleanup (IsActive = 0)
    Swapped --> Swapped : Cleanup with DropBackupTable = 1 (clears Param6)
    Finalized --> Finalized : Re-run CopyDatabaseFinalize (skips Phase A, re-runs Phase B)
    Finalized --> Prepared : Re-run CopyDatabasePrepare (reactivates publication for new pass)
    Cancelled --> Prepared : Re-run CopyDatabasePrepare (reactivates publication for new pass)
```

- `MoveTable*` and `MoveFileGroup*` campaigns can also reactivate an idle inactive publication (when no active configs remain, targeting the same database connection when historical configs exist) through `z.usp_MoveEnsurePublication`.
- Cleanup procedures never delete `z.SyncPublication`, `z.SyncConfig`, `z.SyncProgress`, or `z.SyncHistory` rows and never disable database- or table-level Change Tracking or CDC.

## Online cutover sequence (`z.usp_MoveTableCutover` & `z.usp_MoveFileGroupCutover`)

```mermaid
sequenceDiagram
    participant C as Caller (active transaction)
    participant Cut as z.usp_MoveTableCutover
    participant Sem as System Semaphore
    participant Sync as z.usp_SyncOne
    participant Perm as z.usp_CopyObjectPermission
    participant Swap as z.usp_SwapTable / z.usp_SwapTables

    C->>Cut: Exec Cutover (READ COMMITTED / RR / SERIALIZABLE)
    Cut->>Cut: Validate readiness (Prepared, Init=1, ErrorCount=0, CT valid)
    Cut->>Sem: Acquire transaction-scoped z.Sync:<ConfigID> in ConfigID order (Timeout -1)
    Sem-->>Cut: In-flight Sync ticks finished
    Cut->>Cut: Re-validate settled z.SyncProgress state
    loop Up to FinalSyncIterations (stops when 0 rows)
        Cut->>Sync: Pre-lock online drain delta (skips configs at current CT version)
    end
    Cut->>Cut: Acquire z.usp_SwapTable applock (Timeout 0)
    Cut->>Cut: Acquire TABLOCKX, HOLDLOCK in deterministic object_id order (sources, replacements, external FKs)
    Cut->>Sync: Final guaranteed delta pass under TABLOCKX
    opt Source or replacement has explicit ownership or class=1 permissions
        Cut->>Perm: Copy permissions and ownership (@ReplaceExisting = 1)
    end
    Cut->>Swap: Swap table (1) or batch (>1) inside savepoint
    Cut->>Cut: Drop temporary v_<Replacement>_z_Interface view(s) and triggers
    Cut->>Cut: Disable z.SyncConfig, set Param5 = Swapped and Param6 = BackupTable
    opt MoveFileGroupCutover with DropBackupTable = 1
        Cut->>Cut: Drop now-unused source partition schemes
    end
    Cut-->>C: Return @BackupTables JSON (caller commits or rolls back)
```

## Database copy finalization (`z.usp_CopyDatabaseFinalize`)

`z.usp_CopyDatabaseFinalize` runs outside any caller transaction (`@@trancount = 0`, `IMPLICIT_TRANSACTIONS OFF`) and does **not** acquire source table locks—callers must stop source writes before running it:

```mermaid
flowchart TB
    subgraph PhaseA["Phase A: Data Finish (skipped on re-run once Finalized)"]
        A1["Validate readiness on Prepared configs (Init=1, ErrorCount=0, CT valid)"] --> A2["Acquire session semaphore z.SyncPublication:<PubID> (Timeout 0)"]
        A2 --> A3["Run final z.usp_SyncPublication (@RaiseError = 1)"]
        A3 --> A4["Drop campaign-owned v_<Table>_z_Interface views/triggers in target"]
        A4 --> A5["Set Config IsActive=0, Param5='Finalized', Publication IsActive=0"]
    end

    subgraph PhaseB["Phase B: Idempotent Dependency-Ordered Metadata Finish"]
        B1["1. Advance-only table IDENTITY sync (z.usp_CopyTableIdentity)"] --> B2["2. Principals, role memberships, schema/role ownership (z.usp_CopyDatabasePrincipal)"]
        B2 --> B3["3. XML schema collections, user types, sequences (@SyncCurrentValue=1), synonyms"]
        B3 --> B4["4. FOREIGN KEY constraints (@WithCheck)"]
        B4 --> B5["5. Dependency-ordered views, UDFs, procs, indexed views (z.usp_CopyIndexedView), DML triggers"]
        B5 --> B6["6. DEFAULT constraints and CHECK constraints (@WithCheck)"]
        B6 --> B7["7. Explicit ownership and non-Service-Broker permissions (z.usp_CopyUserPermission)"]
        B7 --> B8["8. Extended properties excluding Service Broker and DB DDL triggers (z.usp_CopyExtendedProperty)"]
    end

    PhaseA --> PhaseB
```

## Shared `020-Sync` metadata contract

CopyMoveSwap stores all campaign state in existing [`020-Sync`](../../020-Sync/docs/architecture.md#metadata-and-state-data-model) tables:

| `020-Sync` Table / Column | Usage in CopyMoveSwap |
| --- | --- |
| `z.SyncConnection` | Local host DB uses `ConnectionID = 1` (`local`). Other same-instance databases register or reuse an active row with `ConnectionString IS NULL` and `DatabaseName` set. Remote `ConnectionString` rows are rejected. |
| `z.SyncPublication` | Groups all configs in a campaign. `SourceTransactionIsolationLevel` defaults to `'read committed'` (`'read uncommitted'` is rejected). `MaxInitializationTasks` and `MaxIncrementalTasks` default to `3` each. |
| `z.SyncPublication.Description` | Stores campaign JSON for `MoveFileGroup` and `CopyDatabase` (see schemas below). `MoveTable` publications have no required JSON schema in `Description`. |
| `z.SyncConfig` | `FilterID` = `ChangeTracking`. `Param1` = quoted source `[schema].[table]`. `Param2` = quoted replacement `[schema].[table]` (`MoveTable`/`MoveFileGroup`) or quoted target `[schema].[table]` (`CopyDatabase`). `TargetObject` = quoted `v_<Target>_z_Interface` view. |
| `z.SyncProgress.Param3` / `Param4` | Change Tracking watermarks managed by `020-Sync`. |
| `z.SyncProgress.Param5` | Campaign lifecycle state: `'Prepared'`, `'Swapped'` (`MoveTable`/`MoveFileGroup`), `'Finalized'` (`CopyDatabase`), or `'Cancelled'`. |
| `z.SyncProgress.Param6` | Resolved unqualified backup table name when `@DropBackupTable = 0` (`MoveTable`/`MoveFileGroup`); `NULL` when dropped or in `CopyDatabase`. |

### `z.SyncPublication.Description` JSON schemas

- **`MoveFileGroup` campaign**:
  ```json
  {
    "Kind": "MoveFileGroup",
    "SourceFileGroup": "FG_Old",
    "TargetFileGroup": "FG_New",
    "PartitionSchemes": [
      { "OldScheme": "PS_Orders", "NewScheme": "PS_Orders_Move_..." }
    ],
    "UnsupportedObjects": [
      { "ObjectClass": "IndexedView", "SchemaName": "dbo", "ObjectName": "v_Orders", "Reason": "IndexedView" }
    ]
  }
  ```
  `UnsupportedObjects` is included only when `@RecordUnsupported = 1` and at least one non-system unsupported object was found; system objects are never written to `Description`.

- **`CopyDatabase` campaign**:
  ```json
  {
    "Kind": "CopyDatabase",
    "SourceDatabase": "AppDB",
    "TargetDatabase": "AppDB_Copy",
    "ExcludeSchemaZ": true,
    "UnsupportedTables": [
      { "SchemaName": "dbo", "TableName": "StagingHeap", "Reason": "NoPrimaryKey" }
    ]
  }
  ```

## Transaction ownership, isolation, and locking summary

| Workflow / Procedure | Caller Transaction (`@ShowPlan = 0`) | Isolation Level | Locking / Semaphore Behavior |
| --- | --- | --- | --- |
| `z.usp_SwapTable`, `z.usp_SwapTables` | **Required** (`@@trancount > 0`); internal `SAVE TRANSACTION` | Inherits caller | Transaction-scoped exclusive applock `z.usp_SwapTable` (`@LockTimeout = 0`) in target DB; deterministic `object_id`-ordered `TABLOCKX, HOLDLOCK` on sources, replacements, external FK tables. |
| `z.usp_MoveTablePrepare`, `z.usp_MoveFileGroupPrepare` | **Optional** (no internal transaction control; outside a transaction recommended for multi-table campaigns) | Inherits caller (`'read uncommitted'` rejected for publication setting) | Brief `Sch-M` lock per table when enabling table-level Change Tracking; `UPDLOCK, HOLDLOCK` on `z.SyncConnection`/`z.SyncPublication` during registration. |
| `z.usp_MoveTableSync`, `z.usp_MoveFileGroupSync`, `z.usp_CopyDatabaseSync` | **Rejected** (`@@trancount > 0` or `IMPLICIT_TRANSACTIONS ON`) | Publication's `SourceTransactionIsolationLevel` (default `'read committed'`) | Whole-publication runs use `z.usp_SyncPublication` (`z.SyncPublication:<PubID>` semaphore + `010-Jobs` WorkerPool when effective workers > 1); single-table/config `MoveTableSync` uses `z.usp_SyncOne` (`z.Sync:<ConfigID>`, `@LockTimeout = 0`). |
| `z.usp_MoveTableCutover`, `z.usp_MoveFileGroupCutover` | **Required** (`@@trancount > 0`); internal `SAVE TRANSACTION` | `READ COMMITTED`, `REPEATABLE READ`, or `SERIALIZABLE` (`READ UNCOMMITTED` and `SNAPSHOT` rejected) | Transaction-scoped `z.Sync:<ConfigID>` semaphores (`@LockTimeout = -1`, `ConfigID` order), `z.usp_SwapTable` applock (`@LockTimeout = 0`), deterministic `object_id`-ordered `TABLOCKX, HOLDLOCK`. |
| `z.usp_MoveTableCleanup`, `z.usp_MoveFileGroupCleanup` | **Required** (`@@trancount > 0`); internal `SAVE TRANSACTION` | Inherits caller | Transaction-scoped `z.Sync:<ConfigID>` semaphores (`@LockTimeout = -1`, `ConfigID` order). |
| `z.usp_MoveIndexedView` | **Optional** when `@Online = 0`; **Rejected** (`@@trancount > 0` or `IMPLICIT_TRANSACTIONS ON`) when `@Online = 1` | Inherits caller | Rebuilds unique clustered index first, then nonclustered indexes via `DROP_EXISTING = ON` with the seven required indexed-view `SET` options. |
| `z.usp_CopyDatabasePrepare` | Opens short internal transactions only for `z.SyncConnection`/`z.SyncPublication` registration | Inherits caller (`'read uncommitted'` rejected for publication setting) | Brief `Sch-M` lock per source table when enabling table-level Change Tracking. |
| `z.usp_CopyDatabaseFinalize` | **Rejected** (`@@trancount > 0` or `IMPLICIT_TRANSACTIONS ON`) | Inherits caller (Phase A sync uses publication isolation) | Session-scoped `z.SyncPublication:<PubID>` semaphore (`@LockTimeout = 0`) in Phase A; **no source table locks** (caller must stop source writes). |
| `z.usp_CopyDatabaseCleanup` | **Optional** (adapts `@LockOwner` to `'Transaction'` if `@@trancount > 0`, `'Session'` otherwise) | Inherits caller | Acquires `z.Sync:<ConfigID>` semaphores (`@LockTimeout = -1`, `ConfigID` order); releases session semaphores per config and in `CATCH`. |

None of the swap or move procedures accept lock-timeout parameters or modify `SET LOCK_TIMEOUT`; table locks respect the caller session's `LOCK_TIMEOUT`.

## Supported objects, filegroup mapping, exclusions, and limits

- **Online filegroup migration (`MoveFileGroup*`)**:
  - **Supported**: Non-partitioned user tables (`is_ms_shipped = 0`) with a non-timestamp primary key whose base table, all indexes, and non-zero `lob_data_space_id` reside 100% on `@SourceFileGroup`; partitioned user tables with a non-timestamp primary key whose indexes are all aligned on a single partition scheme whose active partitions and `NEXT USED` slots reside 100% on `@SourceFileGroup` (cloned on the existing partition function onto `@TargetFileGroup`; scheme names are not swapped back).
  - **Skipped without blocking**: Mixed-filegroup tables, multi-filegroup partition schemes, unaligned partitioned tables, tables without a primary key (`NoPrimaryKey`), indexed views (`IndexedView`—use `z.usp_MoveIndexedView`), tables referenced by `WITH SCHEMABINDING` views/functions (`SchemaBoundDependency`), empty partition schemes (`EmptyPartitionScheme`), tables with features rejected by `z.usp_CopyTableSchema` or `z.usp_SwapTable`, tables with an active prepared move in another publication (`ActiveMoveExists`), and Schema Z's own `z.*` tables when targeting the host database (`SchemaZHostTable`).
  - **System objects**: `is_ms_shipped = 1`, internal tables, Service Broker queues, and system schemas (`sys`, `INFORMATION_SCHEMA`) are never supported, moved, or written to `z.SyncPublication.Description`.
- **Database copy (`CopyDatabase*`)**:
  - **Filegroup mapping**: Source `DEFAULT` filegroup (`is_default = 1`) maps to target `DEFAULT` filegroup regardless of name. Non-default source `ROWS` filegroups required by tables being created, non-SchemaZ `ROWS` partition schemes (including `NEXT USED` slots), or indexed views map by name (using the target database's collation) to writable target `ROWS` filegroups and fail validation upfront if missing or read-only.
  - **Pre-existing target tables**: Matched using target database collation; `Prepare` never drops, alters, or redeploys them and uses them as-is for Sync when source has a valid non-timestamp primary key.
  - **Automatic exclusions**: Service Broker objects/permissions/extended properties and database-level DDL triggers (`parent_class = 0`; use standalone `z.usp_CopySqlModule @ObjectTypes = N'DDL'` if needed). When CDC is enabled on source (`is_cdc_enabled = 1`), SQL Server's `cdc` schema, `cdc` user, capture functions, and `cdc` permissions/extended properties are excluded. When Schema Z is installed in source (`@ExcludeSchemaZ = null` default), schema `z` and unused `PF_SchemaZ*`/`PS_SchemaZ*` are skipped automatically.
  - **Skipped unsupported objects**: Tables without a primary key or with timestamp PKs, memory-optimized, temporal, FileTable, graph, FILESTREAM tables, sparse/masked/encrypted/rule-bound/legacy `ANSI_PADDING OFF` columns, full-text indexes, XML compression, ordered columnstore, selective XML indexes, encrypted/CLR modules, orphaned SQL users, contained password users, application roles, and certificate/key users are skipped with informational messages.
- **Operational limits across workflows**:
  - **Collation**: Assumes the database hosting CopyMoveSwap shares the server and `tempdb` collation; target databases (`@DatabaseName`, `@SourceDatabaseName`, `@TargetDatabaseName`) may use different collations, including case-sensitive collations.
  - **Session defaults**: Swap procedures assume standard session defaults (`SET ROWCOUNT 0`, `SET ANSI_NULL_DFLT_ON ON`).
  - **Distributed transactions**: MSDTC cross-server transactions are not supported in procedures that use `SAVE TRANSACTION`.
  - **Reserved column `__$IsDeleted`**: Source tables containing a column named `__$IsDeleted` are not supported by Change Tracking interface views/triggers.
  - **Change Tracking retention**: Keeping Change Tracking retention from expiring (and avoiding disabling Change Tracking or truncating source tables during an active campaign) is the caller's responsibility; use `@InitDeltaIntervalInSecond > 0` for long initial loads.
  - **Secondary unique-key conflicts**: Generated `TRI_v_<Replacement>_z_Interface` triggers leave non-PK unique-key conflict pre-delete blocks commented out by default (matching `020-Sync`); review and uncomment before Sync if live traffic transfers secondary unique-key values across primary keys.
  - **Rename-restricted tables**: Tables referenced by `WITH SCHEMABINDING` indexed views or functions, CDC-enabled tables, replication articles, or temporal tables cannot be renamed with `sp_rename`; drop and recreate indexed views inside the caller transaction around `z.usp_SwapTable`, `z.usp_SwapTables`, or `z.usp_MoveTableCutover`.
  - **Encrypted/CLR triggers & extended properties**: Swap procedures reject source tables with encrypted (`WITH ENCRYPTION`) or CLR DML triggers upfront and do not copy extended properties from the source table.
  - **SQL Server Agent for parallel Sync**: Whole-publication Sync calls (`z.usp_MoveTableSync`, `z.usp_MoveFileGroupSync`, `z.usp_CopyDatabaseSync`) run through `z.usp_SyncPublication` and require SQL Server Agent whenever total effective workers across initialization and incremental groups exceed `1`.
