# Using Trace (workflows and examples)

[Trace](readme.md) · [Architecture and limitations](architecture.md) · [Framework reference](reference/readme.md)

Use one dedicated connection (without Multiple Active Result Sets) outside any ambient transaction to create a trace, configure events, columns, and filters, start capture, and collect events into a receiving table. Keep that connection open for the entire workflow. The examples below use the current database as the destination.

## Inspecting traces and catalogs

Query `z.v_Trace` to inspect all registered framework traces and their live status, or `z.v_TraceOwned` to limit results to traces created by the current connection. Use `z.v_TraceEvent`, `z.v_TraceColumn`, and `z.v_TraceEventColumn` to discover valid event and column names.

```sql
-- Inspect registered traces and traces owned by this connection
select TraceID, Name, Status, CreatorSessionID, CreatorLoginTime, ReceivingTable
from z.v_Trace;

select TraceID, Name, Status, ReceivingTable
from z.v_TraceOwned;

-- Discover available events and supported columns
select TraceEventID, CategoryName, EventName
from z.v_TraceEvent
where CategoryName = N'TSQL'
order by EventName;

select EventName, ColumnName, DataType, IsFilterable
from z.v_TraceEventColumn
where EventName = N'SQL:BatchCompleted'
order by ColumnName;
```

## Pattern 1: Bounded custom trace

This workflow captures completed SQL batches—including text, start time, duration, and session ID—while excluding the connection running the trace. Collection runs for approximately 30 seconds and then closes the trace; captured rows remain in the default receiving table `z.Trace_DeveloperTrace`.

```sql
declare @TraceID int;

exec z.usp_TraceCreate
	@TraceName = N'DeveloperTrace',
	@Description = N'Capture completed SQL batches excluding this session',
	@TraceID = @TraceID output;

exec z.usp_TraceAddEvents
	@TraceID = @TraceID,
	@EventList = N'SQL:BatchCompleted',
	@EventColumnList = N'TextData,StartTime,Duration,SPID,EventClass';

exec z.usp_TraceAddFilter
	@TraceID = @TraceID,
	@ColumnName = N'SPID',
	@ComparisonOperator = N'<>',
	@Value = @@spid;

exec z.usp_TraceStart @TraceID = @TraceID;

exec z.usp_TraceCollectAndClose
	@MaxDurationInSec = 30,
	@TraceID = @TraceID;
```

**Notes**:
- Configure events, output columns, and filters before the first `z.usp_TraceStart` call. Once native event bindings begin on SQL Server, changing them requires `z.usp_TraceClose` followed by a new `z.usp_TraceCreate`.
- `z.usp_TraceStop` pauses capture and `z.usp_TraceStart` resumes the same trace configuration. Callbacks and destination metadata can still be modified while stopped.
- `@MaxDurationInSec` is a processing deadline rather than a strict wall-clock cutoff if native reads or callbacks block.

## Pattern 2: Collecting multiple traces on one connection

Create and start more than one trace on the same connection before calling `z.usp_TraceCollectAndClose` with no trace selector. Omitting `@TraceID` and `@TraceName` polls every running trace owned by the current `(@@spid, login_time)` connection in turn, writing each trace to its own receiving table and running its own callbacks.

```sql
declare @BatchTraceID int, @ErrorTraceID int;

exec z.usp_TraceCreate @TraceName = N'SlowBatches', @TraceID = @BatchTraceID output;
exec z.usp_TraceAddEvents @TraceID = @BatchTraceID, @EventList = N'SQL:BatchCompleted', @EventColumnList = N'TextData,Duration,SPID';
exec z.usp_TraceAddFilter @TraceID = @BatchTraceID, @ColumnName = N'Duration', @ComparisonOperator = N'>=', @Value = 1000000; -- microseconds
exec z.usp_TraceStart @TraceID = @BatchTraceID;

exec z.usp_TraceCreate @TraceName = N'UserErrors', @TraceID = @ErrorTraceID output;
exec z.usp_TraceAddEvents @TraceID = @ErrorTraceID, @EventList = N'Exception', @EventColumnList = N'Error,Severity,State,SPID';
exec z.usp_TraceStart @TraceID = @ErrorTraceID;

-- Collect all running traces owned by this connection for ~60 seconds, then close them
exec z.usp_TraceCollectAndClose @MaxDurationInSec = 60;
```

## Pattern 3: Selectors and post-insert callbacks

Event and column lists take complete comma-separated catalog names from `z.v_TraceEvent` and `z.v_TraceColumn`. Lists are trimmed and deduplicated, and unknown or empty entries are rejected:

- `z.usp_TraceAddEvents` requires explicit event names; passing `NULL` for `@EventColumnList` inherits already-configured columns.
- Column lists (`z.usp_TraceAddColumns`, `z.usp_TraceRemoveColumns`) and `z.usp_TraceRemoveEvents` accept the literal whole value `all`. `SPID` is retained where supported.

Register stored-procedure callbacks while the trace is stopped using `z.usp_TraceSetTrigger`. Callbacks receive named `@TraceSequence bigint`, `@TraceID int`, and `@EventName nvarchar(128)` parameters inside the collector's transaction after the event row is inserted, and must not commit or roll back that transaction. An `@EventName = N'all'` registration takes precedence over event-specific registrations.

```sql
-- Register a callback while the trace is stopped
exec z.usp_TraceSetTrigger
	@TraceID = @TraceID,
	@EventName = N'SQL:BatchCompleted',
	@ProcedureName = N'dbo.usp_OnBatchCaptured';

-- Remove a callback registration while stopped
exec z.usp_TraceRemoveTrigger
	@TraceID = @TraceID,
	@EventName = N'SQL:BatchCompleted';
```

## Pattern 4: Scripting an existing trace configuration

Use `z.fn_BuildQueryCreateTrace` to export ordered T-SQL statements that recreate a registered trace's events, columns, filters, callbacks, and running state on another connection or database (captured event rows are not copied):

```sql
select Ordinal, Script
from z.fn_BuildQueryCreateTrace(@TraceID)
order by Ordinal;
```

## Pattern 5: Stopping, closing, and abandoned-trace cleanup

`z.usp_TraceStop` and `z.usp_TraceClose` accept explicit `@TraceID` or `@TraceName` selectors—including traces created by another session when SQL Server permissions allow. Omitting selectors affects only traces created by the current connection.

- **Stop** pauses capture; for a running collector polling multiple traces, stopping one trace ends polling for that trace while others continue.
- **Close** stops and closes the native trace and removes framework configuration while retaining the receiving table and collected rows.
- **Cleanup** reaps framework traces whose original creator session has disconnected while preserving traces owned by idle connected sessions.

```sql
exec z.usp_TraceStop @TraceID = 42;
exec z.usp_TraceClose @TraceID = 42;

-- Reap abandoned framework traces after a disconnected owner leaves traces behind
exec z.usp_TraceCleanup;
```

`z.usp_TraceCleanup` requires full server session visibility (`VIEW SERVER STATE` on SQL Server 2019; `VIEW SERVER PERFORMANCE STATE` on SQL Server 2022+). See [Architecture and limitations](architecture.md) for lifecycle details, transaction rules, and operational troubleshooting.
