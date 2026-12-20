# z.TraceBlockedProcessReportActiveSessions

[Monitoring](../readme.md) | [Reference](readme.md) | [Source](../../baseline/2020%20Tables/z.TraceBlockedProcessReportActiveSessions.sql)

## Purpose and behavior

Stores active-request snapshots captured by [z.usp_TakeSnapshotActiveSessionsForBlockedProcessReport](z.usp_TakeSnapshotActiveSessionsForBlockedProcessReport.md) when a blocked-process trace event is processed. Join on `TraceSequence` to [z.TraceBlockedProcessReport](z.TraceBlockedProcessReport.md) to investigate surrounding workload.

Snapshots reflect requests visible when the callback ran rather than an exact replay of the blocking event's moment, and the callback leaves `QueryPlan` `NULL`.

## Columns and defaults

| Column | Type | Required | Default and meaning |
| --- | --- | --- | --- |
| TraceSequence | bigint | Yes | Correlates with `z.TraceBlockedProcessReport.TraceSequence`; partition key |
| SnapshotDate | datetime | Yes | `getdate()` (`DF_z_TraceBlockedProcessReportActiveSessions_SnapshotDate`); local server callback time |
| SessionID | smallint | Yes | Session ID of the captured request |
| ActiveSessionID | bigint | Yes | Time-prefixed `z.SeqGeneralID` (`DF_z_TraceBlockedProcessReportActiveSessions_ActiveSessionID`); row disambiguator |
| Request, wait, resource, transaction, and blocker columns | various | Matches `z.ActiveSessions` | Same 36 diagnostic columns as [z.ActiveSessions](z.ActiveSessions.md) (`StartDate` through `BlockerLastExecutedCommand`), with `QueryPlan` left `NULL` by the callback |

## Constraints and operational limits

- **Primary key and storage**: `PK_z_TraceBlockedProcessReportActiveSessions` on `(TraceSequence, SnapshotDate, SessionID, ActiveSessionID)` with `DATA_COMPRESSION = PAGE` on `PS_SchemaZPartitionGeneric(TraceSequence)`.
- **Foreign keys**: None; rows remain independent of `z.TraceBlockedProcessReport` lifecycle.
- **Baseline deployment**: Creates the table only when absent and does not migrate existing schemas.
