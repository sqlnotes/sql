# Architecture and limitations

[Trace](readme.md) · [Usage and workflows](usage.md) · [Framework reference](reference/readme.md)

Trace connects native SQL Server rowset trace capture (`sp_trace_create`, `sp_trace_setevent`, `sp_trace_setfilter`, `sp_trace_setstatus`, `sp_trace_getdata`) to database receiving tables and optional post-insert stored-procedure callbacks. Each trace registration is independent and owned by the connection that created it.

## Metadata data model

```mermaid
erDiagram
    z_Trace ||--o{ z_TraceEvent : "TraceID (logical)"
    z_Trace ||--o{ z_TraceEventColumn : "TraceID (logical)"
    z_TraceEvent ||--o{ z_TraceEventColumn : "TraceID, EventID (logical)"
    z_Trace ||--o{ z_TraceFilter : "TraceID (logical)"
    z_Trace ||--o{ z_TraceTrigger : "TraceID (logical)"

    z_Trace {
        int TraceID PK
        nvarchar Name UK
        nvarchar Description
        datetime CreationDate
        datetime ModificationDate
        nvarchar ReceivingTable
        int CreatorSessionID UK
        datetime CreatorLoginTime UK
    }
    z_TraceEvent {
        int TraceID PK
        int EventID PK
    }
    z_TraceEventColumn {
        int TraceID PK
        int EventID PK
        int ColumnID PK
    }
    z_TraceFilter {
        int TraceID PK
        int FilterOrdinal PK
        int ColumnID
        varchar LogicOperator
        varchar ComparisonOperator
        sql_variant Value
    }
    z_TraceTrigger {
        int TraceID PK
        nvarchar EventName PK
        nvarchar ProcedureName
    }
```

- **No physical foreign keys**: The five configuration tables have guarded baselines and no enforced foreign keys; relationships are maintained by the Trace procedures. Modify configuration exclusively through the Trace APIs rather than direct DML so metadata stays aligned with SQL Server's native trace state.
- **Session-bound uniqueness**: `z.Trace` uses the native server-assigned `TraceID` as its primary key and enforces uniqueness on `(CreatorSessionID, CreatorLoginTime, Name)`.
- **Generated receiving tables**: When a configured `ReceivingTable` does not yet exist, [z.usp_TraceCollectAndClose](reference/z.usp_TraceCollectAndClose.md) creates it with required base columns `TraceSequence bigint`, `EventID int`, and `EventName nvarchar(128)`, then adds only the configured output columns (mapping legacy `image`/`text` trace types to `varbinary(max)`/`nvarchar(max)`). Existing receiving tables must keep those three base columns non-nullable, non-identity, and non-computed; existing event columns are not retyped. Receiving tables and captured data survive trace closure.

## Trace lifecycle and collection flow

```mermaid
sequenceDiagram
    participant C as Creator Connection
    participant L as Trace Lifecycle Procs
    participant M as Metadata Tables (z.Trace*)
    participant S as SQL Server Trace Engine
    participant R as Receiving Table and Callbacks

    C->>L: Exec z.usp_TraceCreate
    L->>L: Run z.usp_TraceCleanup for disconnected owners
    L->>S: sp_trace_create (rowset trace, stopped)
    S-->>L: Native TraceID
    L->>M: Register z.Trace with CreatorSessionID and CreatorLoginTime
    L-->>C: Return @TraceID

    C->>L: Configure events, columns, filters, and callbacks (while stopped)
    L->>M: Update z.TraceEvent, z.TraceEventColumn, z.TraceFilter, z.TraceTrigger

    C->>L: Exec z.usp_TraceStart
    L->>S: Apply sp_trace_setevent and sp_trace_setfilter on first start
    L->>S: sp_trace_setstatus (Start)

    C->>L: Exec z.usp_TraceCollectAndClose
    loop Poll running owned traces until MaxDurationInSec or all traces end
        L->>S: Read bounded batch via sp_trace_getdata
        S-->>L: Event payload rows
        L->>R: Insert event rows into ReceivingTable
        opt Callback registered in z.TraceTrigger (all overrides event-specific)
            L->>R: Invoke callback with @TraceSequence, @TraceID, @EventName
        end
        L->>R: Commit batch every TransactionDurationInSec or MaxEventsPerTransaction
    end

    L->>S: sp_trace_setstatus (Stop and Close)
    L->>M: Delete z.Trace and child configuration rows (retain ReceivingTable data)
    L-->>C: Return
```

## Native traces and filter semantics

- **Stopped-before-start configuration**: `z.usp_TraceCreate` allocates a stopped rowset trace. Events, output columns, and filters must be configured before the first `z.usp_TraceStart` attempt. Once applying those selections to SQL Server begins, changing them requires `z.usp_TraceClose` followed by `z.usp_TraceCreate`.
- **Pause and resume**: `z.usp_TraceStop` pauses capture and `z.usp_TraceStart` resumes the same trace configuration. Callbacks (`z.usp_TraceSetTrigger` / `z.usp_TraceRemoveTrigger`) and destination metadata can be updated while stopped. Traces have no scheduled stop time and are not automatically recreated after a server restart.
- **No ambient transactions**: Configuration, create, start, stop, close, collection, and cleanup procedures must run outside an active transaction. They run with `XACT_ABORT ON` and reject an ambient caller transaction, making it uncommittable, because native SQL Trace state changes cannot roll back with database metadata.
- **Filter evaluation**: SQL Server evaluates trace filters per column. Predicates on the same column follow their configured `FilterOrdinal` order and `AND`/`OR` `LogicOperator`, while predicates on different columns always combine with `AND`. Filters do not form a single global boolean expression across columns, and native SQL Trace comparison and collation rules apply.

## Collection, batching, and transactions

- **Dedicated non-MARS connection**: `z.usp_TraceCollectAndClose` polls the current connection's selected running traces in turn while native capture continues. Use one dedicated connection without Multiple Active Result Sets (MARS).
- **Atomic event insert and callback**: Each recorded event receives a `TraceSequence` value. Its receiving-table insert and optional callback run in the same collector transaction so database changes succeed or fail together. Callbacks receive named `@TraceSequence`, `@TraceID`, and `@EventName` arguments and must not commit or roll back the collector's transaction. An `all` callback takes precedence over event-specific registrations.
- **Batch commits**: Received events commit approximately every 5 seconds by default (`@TransactionDurationInSec`), or sooner when `@MaxEventsPerTransaction` is reached. Native reads, callbacks, waiting, and scheduling can extend both a commit window and `@MaxDurationInSec`; locks remain held until commit.
- **Failure and external-stop handling**:
  - An externally stopped or closed trace normally ends polling for that trace while other selected traces continue.
  - A read, decode, insert, or callback failure prints trace and operation context, rolls back the current batch (including when a concurrent native read error leaves the transaction uncommittable), attempts cleanup, and rethrows the original SQL error. Earlier committed batches remain, and native events already consumed from `sp_trace_getdata` cannot be re-read through rollback.
  - Normal completion commits pending work, closes the originally selected native traces, and deletes their framework configuration while retaining destination tables and data. Client cancellation may require running `z.usp_TraceCleanup` after disconnect.

## Abandoned traces and session ownership

- **Session identity**: `z.usp_TraceCleanup` closes and unregisters framework traces whose original creator connection has disconnected, matching both `CreatorSessionID` and `CreatorLoginTime`. An idle connected session keeps its traces, and a new connection that reuses a prior `@@spid` does not inherit abandoned traces.
- **Scope and invocation**: `z.usp_TraceCleanup` never targets unregistered SQL Server traces and never infers abandonment from the absence of an active request. `z.usp_TraceCreate` and Monitoring startup invoke cleanup automatically; operators can also run `z.usp_TraceCleanup` explicitly.
- **Visibility requirements**: Cleanup requires full server session visibility (`VIEW SERVER STATE` on SQL Server 2019; `VIEW SERVER PERFORMANCE STATE` on SQL Server 2022+) plus native trace and metadata permissions.

## Installation and legacy transition

System installs sequence, partition, and semaphore foundations before Trace, and Trace installs before [Monitoring](../../020-Monitoring/docs/readme.md), which owns diagnostic presets, tables, and snapshot callbacks. Installation does not start any trace capture.

When upgrading from the former shared-collector design:

- Quiesce collector calls for the maintenance window; this transition is not a concurrent online upgrade.
- The installer pre-script automatically closes registered legacy native generations and clears old trace configuration before baseline replay while retaining diagnostic receiving tables and captured data.
- Direct module execution without the installer pre-script and baseline does not reconcile legacy tables; `z.Trace.sql` rejects populated legacy state rather than guessing which traces to close.
- Any native cleanup failure stops installation and preserves registrations for a safe retry.

## Operational limits and troubleshooting

- **Check trace status and ownership first**: Inspect [z.v_Trace](reference/z.v_Trace.md) and [z.v_TraceOwned](reference/z.v_TraceOwned.md) for registered native `TraceID` values, owner `(CreatorSessionID, CreatorLoginTime)`, receiving table, and `Running`/`Stopped`/`Not Available` status. Configuration, start, and collection must run on the connection that created the trace.
- **Cannot modify events, columns, or filters after start**: Configure events, columns, and filters before the first `z.usp_TraceStart` attempt. Once native event bindings exist, close and recreate the trace to change them. `z.usp_TraceStop` followed by `z.usp_TraceStart` resumes the existing configuration; callbacks and destination metadata can still be changed while stopped.
- **External stop vs. collection errors**: Stopping or closing a trace from another session is normal termination for that trace and does not fail other traces in the same `z.usp_TraceCollectAndClose` call. Actual read, decode, insert, or callback failures print trace and operation context, roll back only the current batch, and rethrow the original SQL error; cleanup failures are reported separately without replacing the original error.
- **Abandoned traces and direct native closure**: Run [z.usp_TraceCleanup](reference/z.usp_TraceCleanup.md) after a creator connection disconnects (idle connected sessions retain ownership). Always use the framework `Stop`/`Close` procedures rather than calling `sp_trace_setstatus` directly, because direct external closure followed by SQL Server reusing the same native trace ID cannot be distinguished from the stored `TraceID` alone.
- **Best-effort transport and missing events**: Bounded `sp_trace_getdata` rowset reads can lose selected events even when native dropped-event counters report zero. Normal completion and frequent polling do not prove complete delivery, and a missing row does not prove a query never executed.
- **Latency and snapshot timing**: Polling multiple traces, native waits, and callbacks can extend commit windows and exceed `@MaxDurationInSec`. Snapshot callbacks observe server state when the event is processed, not at the original event timestamp. No strict callback-latency guarantee is made. The backend remains pure T-SQL SQL Trace without trace files, linked servers, SQLCLR, or external helper receivers.
