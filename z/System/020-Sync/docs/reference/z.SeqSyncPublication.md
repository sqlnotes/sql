# z.SeqSyncPublication

[Sync](../readme.md) | [Reference](readme.md) | [Source](../../baseline/1010%20Sequences/z.SeqSyncPublication.sql)

## Purpose and behavior

Allocates positive `int` identifiers for [z.SyncPublication](z.SyncPublication.md). `z.SyncPublication.PublicationID` uses `next value for z.SeqSyncPublication` as its default constraint (`DF_z_SyncPublication_PublicationID`), so callers creating publications directly or through [z.usp_CreateSyncPublisher](z.usp_CreateSyncPublisher.md) receive a unique identifier automatically.

Installation creates the sequence only when `z.SeqSyncPublication` does not already exist; re-running baseline scripts preserves the current sequence value.

## Definition

| Property | Value |
| --- | --- |
| Data type | `int` |
| Start value | `1` |
| Increment | `1` |
| Minimum value | `1` |
| Maximum value | `2147483647` |
| Cycle | `no cycle` |
| Cache | SQL Server default |

## Operational limits

Sequence numbers are non-transactional: rolled-back inserts or explicit `NEXT VALUE FOR` calls can leave gaps in `PublicationID` values. Because the sequence uses `no cycle`, allocating past `2147483647` raises an overflow error.
