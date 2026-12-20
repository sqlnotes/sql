# System architecture and limitations

[System](readme.md) · [Using shared utilities](usage.md) · [Framework reference](reference/readme.md)

System supplies the common utilities used by the feature modules. Use this page to understand how those modules fit together, what installation sets up, how native-slot semaphores coordinate concurrent callers, and which operational limits affect your SQL. For task-focused examples, start with [Using System](usage.md).

## Schema and deployment boundaries

All children create SQL objects in schema `z`. Partition functions and schemes are database-level; SQL Agent jobs live in `msdb`. Folder ownership controls independent installer histories, not separate SQL schemas. [Installer metadata](../../docs/reference.md) is bootstrapped separately.

```mermaid
flowchart TB
    subgraph Stages["Recursive subsystem deployment order"]
        direction LR
        Pre["pre/"] --> Base["baseline/"]
        Base --> Ver["versions/"]
        Ver --> Mod["modules/"]
        Mod --> Direct["direct .sql"]
        Direct --> Child["child subsystems"]
        Child --> Post["post/"]
    end

    subgraph Tiers["System and child subsystem dependency tiers"]
        direction TB
        Sys["System foundation (shared views, functions, procedures, generic partitions)"]
        T1["Tier 010: 010-Jobs, 010-Partition, 010-Security, 010-Trace"]
        T2["Tier 020: 020-AsyncChannel, 020-Backup, 020-Monitoring, 020-Sync, 020-TaskQueue"]
        T3["Tier 030: 030-CopyMoveSwap"]
        Sys --> T1 --> T2 --> T3
    end

    Stages -. "Applied recursively at each subsystem folder" .-> Tiers
```

System baseline creates [z.SeqGeneralID](reference/z.SeqGeneralID.md), [z.SeqInt](reference/z.SeqInt.md), [z.Settings](reference/z.Settings.md), and the shared bigint/datetime partition functions and schemes in [SchemaZPartitionGeneric.sql](../baseline/2010%20Partitions/SchemaZPartitionGeneric.sql). Shared modules deploy before children. Partition depends on shared date/ID functions, catalog views, and schema-copy helpers. Monitoring, Trace, TaskQueue, Backup, and Sync use System's shared bigint partition scheme; Partition provides boundary and retention maintenance. Root [post](../post) executes after all children.

## Semaphore coordination

[z.usp_AcquireSemaphore](reference/z.usp_AcquireSemaphore.md) and [z.usp_ReleaseSemaphore](reference/z.usp_ReleaseSemaphore.md) coordinate database-local concurrency across cooperating sessions using native SQL Server application locks. Each slot uses the resource name `{Slot}-{Name}`, paired with a `Shared` marker lock on `z.Semaphore:{Name}` in the requested ownership scope (`Transaction` or `Session`).

```mermaid
sequenceDiagram
    participant C as Caller
    participant A as z.usp_AcquireSemaphore
    participant L as SQL Server sp_getapplock
    participant R as z.usp_ReleaseSemaphore

    C->>A: Exec (@SemaphoreName, @TotalCount, @LockOwner, @LockTimeout)
    A->>L: Check existing Exclusive hold on {Slot}-{Name} for requested owner
    alt Already held by requested owner
        A-->>C: Return existing slot (no duplicate lock reference)
    else Held only by the other owner on this connection
        A->>L: Acquire Exclusive on {Slot}-{Name} and Shared on z.Semaphore:{Name}
        A-->>C: Return shared slot (throws 50000 if slot > @TotalCount)
    else Not yet held by this connection
        A->>L: Probe slots 1..@TotalCount for Exclusive lock on {Slot}-{Name}
        alt Slot granted
            L-->>A: Lock granted (status >= 0)
            A->>L: Acquire Shared marker on z.Semaphore:{Name}
            A-->>C: Return acquired slot (> 0)
        else Timeout or failure
            L-->>A: Negative status
            A-->>C: Return negative status
        end
    end
    C->>R: Exec (@SemaphoreName, @Slot, @LockOwner)
    R->>L: Release Exclusive on {Slot}-{Name} and Shared on z.Semaphore:{Name} for requested owner
    R-->>C: Return status (0 if already unheld by that owner)
```

Key coordination rules:

- **Ownership scopes**: `Transaction` ownership (default) requires an open transaction and ends on commit or rollback. `Session` ownership persists across transactions until explicit release or physical disconnection. Both scopes on the same connection can share one numbered slot; the slot becomes available to another connection only after both holds end.
- **Re-entry and capacity**: Reacquiring in the same scope returns the existing slot without incrementing the lock reference count. If the offered `@TotalCount` excludes a slot already held on the connection, acquire throws error `50000`; release the original slot before reacquiring at the smaller capacity. Only the outer caller should release a reacquired permit.
- **Idempotent release**: Releasing a slot not currently held by the requested owner returns `0` without affecting the other scope. Pass `@LockOwner = 'Session'` explicitly when releasing a Session permit.

## Initialization and orchestration

[z.usp_DataInitializationMaster](reference/z.usp_DataInitializationMaster.md) uses [z.usp_ExecuteProcedures](reference/z.usp_ExecuteProcedures.md) to run procedures whose names start with `usp_DataInitialization`, excluding Helper and Master, one at a time in schema and name order (default schema `z`; `NULL` includes all schemas). Each initialization procedure manages its own transactions. Errors are collected while the remaining procedures run, then reported at the end. Use a single initializer when each procedure should run once; overlapping calls can repeat procedures that another call has already finished.

Naming enforcement uses explicit schema/table selectors in [z.usp_ForceNamingConvention](reference/z.usp_ForceNamingConvention.md). Root post passes `@SchemaNames = N'["z"]'`; no schema registry is maintained.

`z.usp_DataInitialization_PartitionedTableDataRetention` inserts missing generic bigint/datetime policies: monthly, interval 1, three future boundaries, an expiration cutoff two intervals before the current period, default filegroup, archive disabled. Root post runs again during repeats and preserves existing policy values.

[z.usp_GeneralHourlyMaintenance](reference/z.usp_GeneralHourlyMaintenance.md) uses [z.usp_ExecuteProcedures](reference/z.usp_ExecuteProcedures.md) to run every schema-`z` procedure starting with `usp_GeneralHourlyMaintenance` (excluding itself), including [z.usp_GeneralHourlyMaintenance_System](reference/z.usp_GeneralHourlyMaintenance_System.md), which runs Partition retention then enables out-of-row large values across eligible tables in the current database. [z.usp_CreateAllServiceJobs](../010-Jobs/modules/1070%20Procedures/z.usp_CreateAllServiceJobs.sql) is defined in Jobs and [z.usp_CreateServiceJob_System](../modules/1070%20Procedures/z.usp_CreateServiceJob_System.sql) in System modules; [DeprecatedObject.sql](../post/DeprecatedObject.sql) removes the retired `General DailyMaintenance` job, and root post calls `z.usp_CreateAllServiceJobs` to dispatch every schema-`z` `usp_CreateServiceJob_*` procedure and remove orphaned schedules.

## Transactions and concurrency

Product errors use `throw`, including error scripts returned by partition builders. Explicit replacements retain error number 50000, severity 16, and their existing message text; parameterized messages are formatted before throwing. `throw` honors `xact_abort`, so validation failures can make an active caller transaction uncommittable. Procedures that reject an active caller transaction enable `xact_abort on` before the guard so SQL Server invalidates that transaction. Procedure session settings return to the caller's settings when the procedure exits.

Functions and views do not start transactions or change persisted rows. Procedures vary: schema-copy execution uses its own transaction or a caller savepoint with `xact_abort on`, while `@ShowPlan = 1` returns scripts without transaction or generated-DDL execution; semaphores use caller-selected application-lock ownership; orchestration does not wrap all calls.

Several catch blocks roll back any open transaction, including the caller's work. Installer serialization protects metadata, not concurrent application DDL or administrative calls. Consult each object reference before nesting procedures.

## Post objects and version marker

[DeprecatedObject.sql](../post/DeprecatedObject.sql) removes System-owned retired objects and jobs on each eligible repeat, grouped by object type. Feature subsystems own their retired-object cleanup in their own `post` folders: [Jobs](../010-Jobs/post/DeprecatedObject.sql), [Backup](../020-Backup/post/DeprecatedObject.sql), [Monitoring](../020-Monitoring/post/DeprecatedObject.sql), and [TaskQueue](../020-TaskQueue/post/DeprecatedObject.sql). Each cleanup runs after its owning subsystem's replacement modules. Schema objects are removed through [z.usp_DropObject](reference/z.usp_DropObject.md), retired System service jobs are removed through `z.usp_RemoveServiceJob`, and unsupported partition objects use guarded statements. [GeneralPostScript.sql](../post/GeneralPostScript.sql) executes initialization, naming enforcement, and general-maintenance job setup. [z.usp_RemoveBlocker](../modules/1070%20Procedures/z.usp_RemoveBlocker.sql) defines a System helper that uses Jobs procedures and functions; its [reference](reference/z.usp_RemoveBlocker.md) describes generated temporary procedures/jobs and session termination.

Retired names and their current replacements:

| Retired object | Current object |
| --- | --- |
| `z.DatabaseSchemas` | Explicit `@SchemaNames`/`@TableNames` arguments to [z.usp_ForceNamingConvention](reference/z.usp_ForceNamingConvention.md) |
| `z.usp_DataInitialization_DatabaseSchemas` | No initialization needed; callers select naming scope explicitly |
| `z.usp_CheckSystemHealthTrace` | `z.usp_CollectSystemHealthEvents` |
| `z.usp_CollectInfo` | Call `z.usp_CollectSystemHealthEvents` and `z.usp_TakeSnapshotActiveSessions` directly as needed |
| `z.usp_DatabaseBackup` | `z.usp_BackupDatabase` |
| `z.usp_GeneralDailyMaintenance` | [z.usp_GeneralHourlyMaintenance_System](reference/z.usp_GeneralHourlyMaintenance_System.md) (invoked through [z.usp_GeneralHourlyMaintenance](reference/z.usp_GeneralHourlyMaintenance.md)) |
| `z.usp_RemoveZSchema` | [z.usp_RemoveSchemaZ](reference/z.usp_RemoveSchemaZ.md) |
| `z.v_ObjectSpaceUsage` | `z.v_IndexSpaceUsed` |
| `z.v_IndexSpaceUsage` | `z.v_IndexSpaceUsed` |
| `z._fn_SecondToTimeString` | [z.fn_FormatDurationSeconds](reference/z.fn_FormatDurationSeconds.md) |
| `z.fn_ConvertToSQLAgentSchedule` | `z.fn_ToSQLAgentSchedule`, `z.fn_FromSQLAgentSchedule` |
| `z.fn_CopyTableSchema` | [z.usp_CopyTableSchema](reference/z.usp_CopyTableSchema.md) |
| `z.fn_BuildQueryCopyTableSchema` | [z.usp_CopyTableSchema](reference/z.usp_CopyTableSchema.md) with `@ShowPlan = 1` for script preview |
| `z.fn_GetZSequenceID` | [z.fn_GenerateZSequenceID](reference/z.fn_GenerateZSequenceID.md)`(null, @SeqGeneralID)` |
| `z.fn_LettersOnly` | [z.fn_ASCIILettersOnly](reference/z.fn_ASCIILettersOnly.md) |
| `z.fn_NumbersOnly` | [z.fn_DigitsOnly](reference/z.fn_DigitsOnly.md) |
| `z.fn_PreviousCommittedRowVersion` | [z.fn_GetLastCommittedRowVersion](reference/z.fn_GetLastCommittedRowVersion.md) |
| `z.fn_ReadLinesFromString` | [z.fn_SplitLines](reference/z.fn_SplitLines.md) |
| `z.fn_SecondsToTimeString` | [z.fn_FormatDurationSeconds](reference/z.fn_FormatDurationSeconds.md) |
| `z.fn_StandardizeSchedule` | `z.fn_CleanseScheduleParameter` |
| `PS_zPartitionGeneric` | `PS_SchemaZPartitionGeneric` |
| `PF_zPartitionGeneric` | `PF_SchemaZPartitionGeneric` |

Update external callers before deploying; schema-bound dependencies can prevent removal. Old partition storage is retained with a message while indexes or partition schemes still reference it. Cleanup does not move table data or rewrite retention-policy rows. Add future retired names to the owning subsystem's `post` cleanup, grouped by object type, and review dependencies before removal. Keep only System-owned retirement in System's post script.

The [0.0.1 marker](../versions/0.0.1/dummy.sql) contains no database-object definition; it establishes System's initial version through installer completion.

## Database settings

System owns [z.Settings](reference/z.Settings.md) and its helpers [z.fn_GetSetting](reference/z.fn_GetSetting.md) and [z.usp_SetSetting](reference/z.usp_SetSetting.md). The guarded table is in baseline, and the getter and setter are in modules. The installer includes baseline when a subsystem has no version folders or when its installed version is `0.0.0` or equals the first version in `versions/`, so System's baseline remains eligible on existing `0.0.1` installations and hash checking skips unchanged ordinary scripts. Installed versions above the first version folder skip baseline. No settings are seeded or consumed automatically, and `z.Settings` does not provide encrypted secret storage.

## Operational limits and troubleshooting

- **SQL Server compatibility**: Schema Z requires SQL Server 2019 (15.x) or later. Older versions cannot read some catalog fields used by [z.v_Indexes](reference/z.v_Indexes.md) or execute all schema-copy options such as `optimize_for_sequential_key`. See [compatibility and permissions](readme.md#compatibility-and-permissions).
- **Environment detection**: [z.fn_IsHostedDatabase](reference/z.fn_IsHostedDatabase.md) combines [z.fn_IsAzureDatabase](reference/z.fn_IsAzureDatabase.md) (`EngineEdition` `5` or `8`) with the [z.fn_IsAmazonRDS](reference/z.fn_IsAmazonRDS.md) heuristic. A SQL Server VM uses its installed SQL Server edition regardless of cloud provider.
- **Naming convention failures**: [z.usp_ForceNamingConvention](reference/z.usp_ForceNamingConvention.md) requires an explicit schema or table selector. Preview with `@ShowPlan = 1` before applying renames. `@IgnoreError = 0` stops on the first rename failure; `@IgnoreError = 1` prints the error and continues with other candidates. Renaming is non-atomic, so completed changes may persist after a later failure. The procedure does not roll back caller work; the caller owns transaction recovery. Selector validation errors are never suppressed by `@IgnoreError`.
- **Semaphore waits and cleanup**: Check that `@SemaphoreName` is nonempty, `@TotalCount` is positive, and an active transaction exists for a `Transaction`-owned permit. A `@LockTimeout` of `0` tries the slot range without waiting; the default `-1` waits indefinitely. Pass the slot returned by [z.usp_AcquireSemaphore](reference/z.usp_AcquireSemaphore.md) for a multi-slot semaphore and pass the matching `@LockOwner` (`'Session'` requires explicit `@LockOwner = 'Session'` on release). If a client interruption occurs before a Session-owned slot is returned to the caller, closing the physical connection releases the slot.
- **Generated SQL and schema copy limits**: [z.usp_CopyTableSchema](reference/z.usp_CopyTableSchema.md) preserves identity seed/increment when requested and selects table/index/default categories independently, but it does not clone foreign keys, `CHECK` constraints, triggers, permissions, or extended properties—use the dedicated [cross-database copy procedures](reference/readme.md#cross-database-schema-and-metadata-copy-procedures) when those objects are needed. `@ShowPlan = 1` returns ordered scripts without executing generated SQL; `@PrintCode = 1` alone prints and executes. With `@CopyTableSchema = 0`, an existing target is required. [z.fn_BuildQueryMergeTable](reference/z.fn_BuildQueryMergeTable.md) leaves a source-query placeholder (`--<<YourQuery>>`). [z.usp_GetQueryResultToSQL](reference/z.usp_GetQueryResultToSQL.md) formats temporal values with style `120` (sub-second fractional precision is truncated). Always validate generated output against representative data.
- **Removal**: [z.usp_RemoveSchemaZ](reference/z.usp_RemoveSchemaZ.md) drops `z` plan guides, schema objects (including bound Service Broker services before queues), user-defined types, XML schema collections, shared AsyncChannel Broker contracts/message types, generic partition schemes/functions, itself, and schema `z`. External objects outside schema `z` (such as SQL Agent jobs in `msdb` or cross-schema references) are not automatically removed and can block dropping referenced objects or schema `z`.
