# z.Trace

[Trace](../readme.md) | [Reference](readme.md) | [Source](../../baseline/2020%20Tables/z.Trace.sql)

## Purpose and behavior

Registers each native SQL Server rowset trace managed by the Trace framework, along with its friendly name, description, receiving table, timestamps, and owning connection metadata. `TraceID` is the server-assigned SQL Server trace ID rather than an identity column.

`CreatorSessionID` and `CreatorLoginTime` together identify the exact connection that created the trace, so a later connection that reuses the same session ID does not inherit ownership of an abandoned trace. Closing a trace removes its row from `z.Trace` and its child configuration tables while retaining the receiving table and any captured event data.

Manage rows through the Trace lifecycle procedures ([z.usp_TraceCreate](z.usp_TraceCreate.md), [z.usp_TraceStart](z.usp_TraceStart.md), [z.usp_TraceStop](z.usp_TraceStop.md), [z.usp_TraceClose](z.usp_TraceClose.md), and [z.usp_TraceCleanup](z.usp_TraceCleanup.md)) rather than editing this table directly, so framework metadata stays synchronized with SQL Server's native traces.

## Columns and defaults

| Column | Type | Required | Default and meaning |
| --- | --- | --- | --- |
| TraceID | int | Yes | Native SQL Server trace ID (`sys.traces.id`); primary key |
| Name | nvarchar(128) | Yes | Trace name, unique per creator session and login time |
| Description | nvarchar(max) | No | Optional caller-supplied description |
| CreationDate | datetime | Yes | `getdate()` (`DF_z_Trace_CreationDate`); timestamp when the trace registration was created |
| ModificationDate | datetime | Yes | `getdate()` (`DF_z_Trace_ModificationDate`); timestamp of the most recent configuration or metadata update |
| ReceivingTable | nvarchar(128) | Yes | Destination table name where [z.usp_TraceCollectAndClose](z.usp_TraceCollectAndClose.md) inserts captured events |
| CreatorSessionID | int | Yes | `@@spid` of the connection that created the trace |
| CreatorLoginTime | datetime | Yes | `login_time` from `sys.dm_exec_sessions` for the creating connection |

## Constraints and operational limits

- **Primary key and uniqueness**: `PK_z_Trace` on `(TraceID)` and `UQ_z_Trace_CreatorSessionID_CreatorLoginTime_Name` on `(CreatorSessionID, CreatorLoginTime, Name)`.
- **No physical foreign keys**: Child configuration tables ([z.TraceEvent](z.TraceEvent.md), [z.TraceEventColumn](z.TraceEventColumn.md), [z.TraceFilter](z.TraceFilter.md), and [z.TraceTrigger](z.TraceTrigger.md)) reference `TraceID` logically without enforced foreign keys. Always use the Trace procedures to create, modify, or close traces.
- **Upgrade guard**: The baseline script rejects direct replay against a populated legacy shared-collector schema (`CollectorUUID` present or `TraceID` defined as `IDENTITY`); run the installer during a maintenance window with collector calls quiesced to transition legacy registrations safely.
- **Inspection**: Use [z.v_Trace](z.v_Trace.md) to view registered traces with live native status (`Running`, `Stopped`, or `Not Available`), or [z.v_TraceOwned](z.v_TraceOwned.md) to filter to the current connection.

## Dependencies

Referenced by [z.v_Trace](z.v_Trace.md), [z.v_TraceOwned](z.v_TraceOwned.md), [z.fn_BuildQueryCreateTrace](z.fn_BuildQueryCreateTrace.md), and the Trace lifecycle, configuration, collection, and cleanup procedures.
