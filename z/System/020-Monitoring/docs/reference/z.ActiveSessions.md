# z.ActiveSessions

[Monitoring](../readme.md) | [Reference](readme.md) | [Source](../../baseline/2020%20Tables/z.ActiveSessions.sql)

## Purpose and behavior

Stores point-in-time active-request snapshots saved by [z.usp_TakeSnapshotActiveSessions](z.usp_TakeSnapshotActiveSessions.md) from [z.v_ActiveSessions](z.v_ActiveSessions.md), allowing investigation after the requests finish. Each collection appends rows tagged with local `SnapshotDate` rather than replacing earlier snapshots.

Measurements retain DMV units: `CPU`, `WaitTime`, and `TotalElapsedTime` are in milliseconds, read/write counts are DMV counters, and `GrantedMemory` is in 8-KB pages. Query text, plans, login names, and client details can be sensitive; restrict table access accordingly.

## Columns and defaults

| Column | Type | Required | Default and meaning |
| --- | --- | --- | --- |
| SnapshotDate | datetime | Yes | `getdate()` (`DF_z_ActiveSessions_SnapshotDate`); local server collection time |
| SessionID | smallint | Yes | Session ID of the captured request |
| ActiveSessionID | bigint | Yes | Time-prefixed `z.SeqGeneralID` (`DF_z_ActiveSessions_ActiveSessionID`); partition key and row disambiguator |
| StartDate | datetime | Yes | Request start time from `sys.dm_exec_requests` |
| BlockerSessionID | smallint | No | Blocking session ID, when blocked |
| DurationInSecond | int | No | Elapsed seconds from `StartDate` to snapshot time |
| Status | nvarchar(30) | Yes | Request status |
| Command | nvarchar(32) | Yes | Current command |
| WaitType | nvarchar(60) | No | Current wait type |
| WaitTime | int | Yes | Current wait duration in milliseconds |
| WaitResource | nvarchar(256) | Yes | Wait resource descriptor |
| LastWaitType | nvarchar(60) | Yes | Most recent wait type |
| CPU | int | Yes | CPU time in milliseconds |
| Reads | bigint | Yes | Physical reads counter |
| Writes | bigint | Yes | Writes counter |
| LogicalReads | bigint | Yes | Logical reads counter |
| TotalElapsedTime | int | Yes | Total elapsed time in milliseconds |
| DatabaseName | nvarchar(128) | No | Context database name |
| SQLText | nvarchar(max) | No | Batch SQL text |
| QueryPlan | xml | No | XML execution plan, when available |
| GrantedMemory | int | Yes | Granted query memory in pages |
| NestedLevel | int | Yes | Execution nesting level |
| RowCount | bigint | Yes | Rows returned by the request |
| OpenTranCount | int | Yes | Open transaction count |
| TransactionIsolationLevel | smallint | Yes | Transaction isolation level code |
| ExecutingManagedCode | bit | Yes | Native managed-code execution flag |
| MaxVersionTraversed | int | No | Maximum version chain length traversed (snapshot transactions only) |
| AverageVersionChainTraversed | float | No | Average version chain length traversed (snapshot transactions only) |
| TranDurationInSecond | bigint | No | Elapsed snapshot transaction duration in seconds |
| LoginName | nvarchar(128) | No | Request session login name |
| HostName | nvarchar(128) | No | Request client host name |
| HostAddress | nvarchar(48) | No | Request client network address |
| ApplicationName | nvarchar(128) | No | Request client application name |
| BlockerLoginName | nvarchar(128) | No | Blocking session login name |
| BlockerHostName | nvarchar(128) | No | Blocking session client host name |
| BlockerAddress | nvarchar(48) | No | Blocking session client network address |
| BlockerApplicationName | nvarchar(128) | No | Blocking session client application name |
| BlockerQuery | nvarchar(max) | No | Blocker's active or most recent batch SQL text |
| BlockerLastExecutedCommand | nvarchar(max) | No | Blocker's last submitted input buffer command |

## Constraints and operational limits

- **Primary key and storage**: `PK_z_ActiveSessions` on `(SnapshotDate, SessionID, ActiveSessionID)` with `DATA_COMPRESSION = PAGE` on `PS_SchemaZPartitionGeneric(ActiveSessionID)`.
- **Foreign keys**: None.
- **Baseline deployment**: The guarded baseline creates the table only when absent and does not migrate existing schemas.
- **Retention**: No automatic cleanup is performed by the snapshot collector; shared `010-Partition` maintenance manages `PS_SchemaZPartitionGeneric` boundaries and retention.
