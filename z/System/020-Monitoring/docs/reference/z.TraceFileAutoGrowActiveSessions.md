# z.TraceFileAutoGrowActiveSessions

[Monitoring](../readme.md) | [Reference](readme.md) | [Source](../../baseline/2020%20Tables/z.TraceFileAutoGrowActiveSessions.sql)

## Purpose and behavior

Stores active-request snapshots captured by [z.usp_TakeSnapshotActiveSessionsForFileAutoGrow](z.usp_TakeSnapshotActiveSessionsForFileAutoGrow.md) when a file-growth trace event is processed. Join on `TraceSequence` to [z.TraceFileAutoGrow](z.TraceFileAutoGrow.md) to investigate what was running around the file growth.

Snapshots reflect requests visible when the callback ran rather than an exact replay of event-time activity, and the callback reads [z.v_ActiveSessionsNoPlan](z.v_ActiveSessionsNoPlan.md) so `QueryPlan` remains `NULL`.

## Columns and defaults

| Column | Type | Required | Default and meaning |
| --- | --- | --- | --- |
| TraceSequence | bigint | Yes | Correlates with `z.TraceFileAutoGrow.TraceSequence`; partition key |
| SnapshotDate | datetime | Yes | `getdate()` (`DF_z_TraceFileAutoGrowActiveSessions_SnapshotDate`); local server callback time |
| SessionID | smallint | Yes | Session ID of the captured request |
| ActiveSessionID | bigint | Yes | Time-prefixed `z.SeqGeneralID` (`DF_z_TraceFileAutoGrowActiveSessions_ActiveSessionID`); row disambiguator |
| Request, wait, resource, transaction, and blocker columns | various | Matches `z.ActiveSessions` | Same 36 diagnostic columns as [z.ActiveSessions](z.ActiveSessions.md) (`StartDate` through `BlockerLastExecutedCommand`), with `QueryPlan` left `NULL` by the callback |

## Constraints and operational limits

- **Primary key and storage**: `PK_z_TraceFileAutoGrowActiveSessions` on `(TraceSequence, SnapshotDate, SessionID, ActiveSessionID)` with `DATA_COMPRESSION = PAGE` on `PS_SchemaZPartitionGeneric(TraceSequence)`.
- **Foreign keys**: None; rows remain independent of `z.TraceFileAutoGrow` lifecycle.
- **Baseline deployment**: Creates the table only when absent and does not migrate existing schemas.
