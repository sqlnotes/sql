# z.SyncPublication

[Sync](../readme.md) | [Reference](readme.md) | [Source](../../baseline/2020%20Tables/z.SyncPublication.sql) | [Foreign keys](../../baseline/2030%20Foreign%20Keys/z.SyncPublication.sql)

## Purpose and behavior

Groups [z.SyncConfig](z.SyncConfig.md) rows that share a source connection, a target connection, source transaction isolation level, task concurrency limits, and sync interval. A publication defines where data moves from and to; individual configs under that publication define which tables or queries are copied.

Installation creates the table when absent and seeds no rows. Applications typically create or look up publications with [z.usp_CreateSyncPublisher](z.usp_CreateSyncPublisher.md), inspect publication endpoints and lock-based running status with [z.v_SyncPublication](z.v_SyncPublication.md), and remove publications with [z.usp_SyncRemovePublication](z.usp_SyncRemovePublication.md).

## Columns and defaults

| Column | Type | Required | Default and meaning |
| --- | --- | --- | --- |
| PublicationID | int | Yes | `next value for z.SeqSyncPublication` (`DF_z_SyncPublication_PublicationID`); primary key |
| Name | nvarchar(128) | Yes | Unique publication name; trimmed and non-empty |
| Description | nvarchar(max) | No | Optional application description |
| SourceConnectionID | int | Yes | Source endpoint in [z.SyncConnection](z.SyncConnection.md) |
| SourceTransactionIsolationLevel | varchar(32) | Yes | `'read uncommitted'` (`DF_z_SyncPublication_SourceTransactionIsolationLevel`); isolation level applied when reading from the source |
| TargetConnectionID | int | Yes | Target endpoint in [z.SyncConnection](z.SyncConnection.md) |
| MaxInitializationTasks | int | Yes | `3` (`DF_z_SyncPublication_MaxInitializationTasks`); positive maximum concurrent initialization tasks |
| MaxIncrementalTasks | int | Yes | `3` (`DF_z_SyncPublication_MaxIncrementalTasks`); positive maximum concurrent incremental tasks |
| SyncIntervalInSecond | int | Yes | `30` (`DF_z_SyncPublication_SyncIntervalInSecond`); nonnegative interval between sync runs in seconds |
| IsActive | bit | Yes | `1` (`DF_z_SyncPublication_IsActive`); setting to `0` deactivates all configs in this publication |

## Constraints and operational limits

- **Primary key and index**: `PK_z_SyncPublication` on `(PublicationID)` and unique index `IX_z_SyncPublication_Name` on `(Name)`.
- **Foreign keys**:
  - `FK_z_SyncPublication_SyncConnection_SourceConnectionID` references `z.SyncConnection(ConnectionID)`.
  - `FK_z_SyncPublication_SyncConnection_TargetConnectionID` references `z.SyncConnection(ConnectionID)`.
- **Check constraints**:
  - `CK_z_SyncPublication_Name`: `datalength(Name) = datalength(trim(Name)) and Name <> ''`.
  - `CK_z_SyncPublication_SourceTransactionIsolationLevel`: case-insensitive (`Latin1_General_100_CI_AS`) membership in `'read uncommitted'`, `'read committed'`, `'repeatable read'`, `'snapshot'`, or `'serializable'`.
  - `CK_z_SyncPublication_MaxInitializationTasks`: `MaxInitializationTasks > 0`.
  - `CK_z_SyncPublication_MaxIncrementalTasks`: `MaxIncrementalTasks > 0`.
  - `CK_z_SyncPublication_SyncIntervalInSecond`: `SyncIntervalInSecond >= 0`.
- **Child references**: [z.SyncConfig](z.SyncConfig.md) and [z.SyncSubscriptionInitializationScript](z.SyncSubscriptionInitializationScript.md) reference `PublicationID`.

`SourceConnectionID` and `TargetConnectionID` may reference the same connection (for example, `ConnectionID = 1` for intra-database sync); callers must ensure each config's source and `TargetObject` resolve to different physical tables. `MaxInitializationTasks`, `MaxIncrementalTasks`, and `SyncIntervalInSecond` are scheduler settings used by external orchestrators and are not enforced internally by a single `z.usp_SyncOne` call.
