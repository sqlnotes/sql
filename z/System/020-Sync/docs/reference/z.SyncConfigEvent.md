# z.SyncConfigEvent

[Sync](../readme.md) | [Reference](readme.md) | [Source](../../baseline/2020%20Tables/z.SyncConfigEvent.sql) | [Foreign keys](../../baseline/2030%20Foreign%20Keys/z.SyncConfigEvent.sql)

## Purpose and behavior

Stores optional T-SQL lifecycle hook scripts for a [z.SyncConfig](z.SyncConfig.md). Up to 12 hooks can be attached to a single config—one for each combination of `ExecutionSide` (`Controller`, `Source`, `Target`) and `EventType` (`PreExecution`, `PreBatch`, `PostBatch`, `PostExecution`).

Installation creates the table when absent and seeds no rows. Hooks are typically managed through [z.usp_CreateSyncConfig](z.usp_CreateSyncConfig.md) and executed at the corresponding points during [z.usp_SyncCopy](z.usp_SyncCopy.md).

## Columns and defaults

| Column | Type | Required | Default and meaning |
| --- | --- | --- | --- |
| ConfigID | int | Yes | Owning config in `z.SyncConfig`; leading primary key column |
| ExecutionSide | varchar(10) | Yes | Database context where the script runs: `Controller`, `Source`, or `Target` |
| EventType | varchar(20) | Yes | Lifecycle stage: `PreExecution`, `PreBatch`, `PostBatch`, or `PostExecution` |
| Script | nvarchar(max) | Yes | T-SQL batch executed when the hook fires |

## Constraints and operational limits

- **Primary key**: `PK_z_SyncConfigEvent` on `(ConfigID, ExecutionSide, EventType)`.
- **Foreign key**: `FK_z_SyncConfigEvent_SyncConfig_ConfigID` references `z.SyncConfig(ConfigID)`.
- **Check constraints**:
  - `CK_z_SyncConfigEvent_ExecutionSide`: `ExecutionSide in ('Controller', 'Source', 'Target')`.
  - `CK_z_SyncConfigEvent_EventType`: `EventType in ('PreExecution', 'PreBatch', 'PostBatch', 'PostExecution')`.

`PreBatch` and `PostBatch` hooks fire around each copied batch; keep them lightweight when `BatchSize` is small. Hook errors propagate to the caller and abort the run. See [usage and ETL patterns](../usage.md) for common staging, truncation, and post-load merge patterns.
