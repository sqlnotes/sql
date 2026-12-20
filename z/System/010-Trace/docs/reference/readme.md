# Framework reference

[Trace](../readme.md)

Choose an object below to inspect trace catalogs and registrations, configure events, columns, filters, and callbacks, or manage trace lifecycle, collection, and abandoned-trace cleanup. Start with [usage and workflows](../usage.md) for end-to-end examples, and see [architecture and limitations](../architecture.md) for metadata diagrams, lifecycle flow, transaction rules, and operational troubleshooting.

## Tables

| Object | Responsibility |
| --- | --- |
| [z.Trace](z.Trace.md) | Registers native SQL Server rowset traces, receiving tables, timestamps, and owning `(CreatorSessionID, CreatorLoginTime)` connections |
| [z.TraceEvent](z.TraceEvent.md) | Stores selected SQL Trace event IDs for each registered trace |
| [z.TraceEventColumn](z.TraceEventColumn.md) | Stores selected output column IDs for each configured trace event |
| [z.TraceFilter](z.TraceFilter.md) | Stores ordered, typed `sp_trace_setfilter` predicates per trace |
| [z.TraceTrigger](z.TraceTrigger.md) | Stores stored-procedure callback registrations invoked after event insertion |

## Views

| Object | Responsibility |
| --- | --- |
| [z.v_Trace](z.v_Trace.md) | Lists registered framework traces with receiving tables, owner sessions, and live `Running`/`Stopped`/`Not Available` status |
| [z.v_TraceOwned](z.v_TraceOwned.md) | Lists registered traces created by the current connection (`@@spid` and `login_time`) |
| [z.v_TraceEvent](z.v_TraceEvent.md) | Lists available SQL Server Trace event classes and categories from `sys.trace_events` |
| [z.v_TraceColumn](z.v_TraceColumn.md) | Lists SQL Trace columns, normalized receiving-table type definitions, and filterability flags |
| [z.v_TraceEventColumn](z.v_TraceEventColumn.md) | Lists supported event-to-column bindings from `sys.trace_event_bindings` |

[z.usp_TraceRefreshMetaData](z.usp_TraceRefreshMetaData.md) also generates two dynamic matrix views during deployment: `z.v_TraceMetaData` (event-by-column capability matrix) and `z.v_TraceDefinition` (live SQL Server trace event/column/filter matrix).

## Function

| Object | Responsibility |
| --- | --- |
| [z.fn_BuildQueryCreateTrace](z.fn_BuildQueryCreateTrace.md) | Generates ordered T-SQL statements to recreate a registered trace's events, columns, filters, callbacks, and running state |

## Lifecycle and configuration procedures

| Object | Responsibility |
| --- | --- |
| [z.usp_TraceCreate](z.usp_TraceCreate.md) | Reaps abandoned traces, allocates a new native SQL Server rowset trace, and registers it in `z.Trace` |
| [z.usp_TraceAddEvents](z.usp_TraceAddEvents.md) | Adds SQL Trace event classes and optional output columns to a stopped trace |
| [z.usp_TraceRemoveEvents](z.usp_TraceRemoveEvents.md) | Removes specific event classes (or `all`) from a stopped trace |
| [z.usp_TraceAddColumns](z.usp_TraceAddColumns.md) | Adds output columns (or `all`) to configured events on a stopped trace |
| [z.usp_TraceRemoveColumns](z.usp_TraceRemoveColumns.md) | Removes output columns (or `all`) from configured events on a stopped trace while retaining `SPID` where supported |
| [z.usp_TraceAddFilter](z.usp_TraceAddFilter.md) | Appends an ordered, typed filter predicate to a stopped trace before first start |
| [z.usp_TraceSetTrigger](z.usp_TraceSetTrigger.md) | Registers or updates a post-insert stored-procedure callback for an event or `all` on a stopped trace |
| [z.usp_TraceRemoveTrigger](z.usp_TraceRemoveTrigger.md) | Removes a post-insert callback registration from a stopped trace |
| [z.usp_TraceStart](z.usp_TraceStart.md) | Applies configured events, columns, and filters on first start and starts native trace capture |
| [z.usp_TraceStop](z.usp_TraceStop.md) | Pauses capture on one or more running traces without removing configuration |
| [z.usp_TraceClose](z.usp_TraceClose.md) | Stops and closes native traces and removes their framework metadata while preserving receiving tables and data |
| [z.usp_TraceAssertOwner](z.usp_TraceAssertOwner.md) | Validates trace registration lookup, creator session ownership, and stopped/running state for Trace procedures |

## Collection and maintenance procedures

| Object | Responsibility |
| --- | --- |
| [z.usp_TraceCollectAndClose](z.usp_TraceCollectAndClose.md) | Polls running owned traces in batches, materializes receiving tables, invokes callbacks, and closes the selected traces |
| [z.usp_TraceCleanup](z.usp_TraceCleanup.md) | Stops, closes, and unregisters abandoned framework traces whose creator connection has ended |
| [z.usp_TraceRefreshMetaData](z.usp_TraceRefreshMetaData.md) | Regenerates the `z.v_TraceMetaData` and `z.v_TraceDefinition` views from the server's trace catalog |
