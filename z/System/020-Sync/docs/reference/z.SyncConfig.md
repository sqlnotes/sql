# z.SyncConfig

[Sync](../readme.md) | [Reference](readme.md) | [Source](../../baseline/2020%20Tables/z.SyncConfig.sql) | [Foreign keys](../../baseline/2030%20Foreign%20Keys/z.SyncConfig.sql) | [Migration 0.0.1](../../versions/0.0.1/z.SyncConfig.InitDeltaIntervalInSecond.sql)

## Purpose and behavior

Stores per-table or custom ETL synchronization definitions belonging to a [z.SyncPublication](z.SyncPublication.md). Each row binds a source query (`InitializationScript` and `FilteredScript`), a [z.SyncFilter](z.SyncFilter.md) strategy, optional static filter inputs (`Param1` and `Param2`), a `TargetObject`, and execution settings (`BatchSize`, `InitDeltaIntervalInSecond`, and `IsActive`).

Installation creates the table when absent and seeds no rows. Applications create or update configs with [z.usp_SyncGenerateConfig](z.usp_SyncGenerateConfig.md) for standard table syncs or [z.usp_CreateSyncConfig](z.usp_CreateSyncConfig.md) for custom queries and lifecycle hooks, and execute them with [z.usp_SyncOne](z.usp_SyncOne.md).

## Columns and defaults

| Column | Type | Required | Default and meaning |
| --- | --- | --- | --- |
| ConfigID | int | Yes | `next value for z.SeqSyncConfig` (`DF_z_SyncConfig_ConfigID`); primary key |
| PublicationID | int | Yes | Owning publication in `z.SyncPublication`; indexed (`IX_z_SyncConfig_PublicationID`) |
| Name | nvarchar(300) | Yes | Unique config name; trimmed and non-empty. Standard table configs follow [z.fn_SyncGetConfigName](z.fn_SyncGetConfigName.md) |
| Description | nvarchar(max) | No | Optional application description |
| InitializationScript | nvarchar(max) | No | Source `SELECT` script used when `IsInitializationCompleted = 0`. When NULL, execution falls back to `FilteredScript` |
| FilterID | int | Yes | Watermark strategy in `z.SyncFilter` |
| FilteredScript | nvarchar(max) | Yes | Incremental source `SELECT` script evaluated with runtime watermark parameters (`@Param1`–`@Param6`) |
| Param1 | sql_variant | No | Optional static filter parameter (commonly the source table name for built-in filters) |
| Param2 | sql_variant | No | Optional static filter parameter (commonly the filter column name for `Field` or `Back5MinuteForward1Hour` filters) |
| TargetObject | nvarchar(256) | Yes | Destination table or interface view name on the target database; non-empty after trimming |
| BatchSize | int | Yes | `1500` (`DF_z_SyncConfig_BatchSize`); rows per batch during transfer (zero or negative runs as a single batch in `z.usp_SyncCopy`) |
| InitDeltaIntervalInSecond | int | Yes | `0` (`DF_z_SyncConfig_InitDeltaIntervalInSecond`); opt-in interval in seconds for periodic interleaved deltas between initialization batches (`0` disables interleaving; auto-skipped for `Snapshot`, `BatchSize <= 0`, or null `InitializationScript`) |
| IsActive | bit | Yes | `1` (`DF_z_SyncConfig_IsActive`); disables or enables execution for this config |

## Constraints and operational limits

- **Primary key and indexes**: `PK_z_SyncConfig` on `(ConfigID)`, unique constraint `UQ_z_SyncConfig_Name` on `(Name)`, and nonclustered index `IX_z_SyncConfig_PublicationID` on `(PublicationID)`.
- **Foreign keys**: `FK_z_SyncConfig_SyncPublication_PublicationID` references `z.SyncPublication(PublicationID)`, and `FK_z_SyncConfig_SyncFilter_FilterID` references `z.SyncFilter(FilterID)`.
- **Check constraints**:
  - `CK_z_SyncConfig_Name`: `datalength(Name) = datalength(trim(Name)) and Name <> N''` (rejects empty strings and leading/trailing spaces).
  - `CK_z_SyncConfig_TargetObject`: `len(trim(TargetObject)) > 0`.
  - `CK_z_SyncConfig_InitDeltaIntervalInSecond`: `InitDeltaIntervalInSecond >= 0`.
- **Child references**: [z.SyncConfigEvent](z.SyncConfigEvent.md), [z.SyncProgress](z.SyncProgress.md), and [z.SyncSubscriptionInitializationScript](z.SyncSubscriptionInitializationScript.md) hold foreign keys referencing `z.SyncConfig(ConfigID)`, so delete child rows before removing a config.

Effective runtime activity combines `z.SyncConfig.IsActive`, its publication's `IsActive`, and both source and target connection `IsActive` flags; inspect [z.v_SyncProgress](z.v_SyncProgress.md) to view effective activity and current status.
