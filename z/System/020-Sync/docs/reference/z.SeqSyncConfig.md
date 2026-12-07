# z.SeqSyncConfig

[Sync](../readme.md) | [Reference](readme.md) | [Source](../../baseline/1010%20Sequences/z.SeqSyncConfig.sql)

## Purpose and behavior

Allocates positive `int` identifiers for [z.SyncConfig](z.SyncConfig.md). `z.SyncConfig.ConfigID` uses `next value for z.SeqSyncConfig` as its default constraint (`DF_z_SyncConfig_ConfigID`), so callers inserting directly or through [z.usp_CreateSyncConfig](z.usp_CreateSyncConfig.md) and [z.usp_SyncGenerateConfig](z.usp_SyncGenerateConfig.md) receive a unique identifier automatically.

Installation creates the sequence only when `z.SeqSyncConfig` does not already exist; re-running baseline scripts preserves the current sequence value.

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

Sequence numbers are non-transactional: rolled-back inserts or explicit `NEXT VALUE FOR` calls can leave gaps in `ConfigID` values. Because the sequence uses `no cycle`, allocating past `2147483647` raises an overflow error.
