# z.SyncFilter

[Sync](../readme.md) | [Reference](readme.md) | [Source](../../baseline/2020%20Tables/z.SyncFilter.sql)

## Purpose and behavior

Stores reusable T-SQL filter scripts that calculate incremental watermark boundaries and decide whether a run performs initialization or incremental sync. Each [z.SyncConfig](z.SyncConfig.md) references one `FilterID`, and [z.usp_SyncEvaluateFilter](z.usp_SyncEvaluateFilter.md) executes its `Script` on the source database before copying data.

Installation creates the table when absent; System post-deployment runs [z.usp_DataInitialization_SyncFilter](z.usp_DataInitialization_SyncFilter.md) to seed ten built-in filters (`FilterID` `1`–`10`). Applications may also add custom filters with explicit IDs.

## Columns and defaults

| Column | Type | Required | Default and meaning |
| --- | --- | --- | --- |
| FilterID | int | Yes | Explicit filter identifier; primary key (`1`–`10` seeded by default) |
| Name | nvarchar(128) | Yes | Unique filter name |
| Script | nvarchar(max) | Yes | T-SQL block executed on the source database with `@IsInitializationCompleted` and `@Param1`–`@Param6` |

## Seeded filters

| FilterID | Name | Summary |
| --- | --- | --- |
| `1` | `RowVersion` | Advances a `rowversion` upper bound using `min_active_rowversion() - 1` |
| `2` | `ChangeTracking` | Tracks `CHANGE_TRACKING_CURRENT_VERSION()` and `CHANGE_TRACKING_MIN_VALID_VERSION()` for `@Param1` |
| `3` | `ChangeDataCapture` | Tracks CDC LSN boundaries for `SchemaZSync_<Schema>_<Table>` on `@Param1` |
| `4` | `Snapshot` | Forces `@IsInitializationCompleted = 0` on every run for full reload |
| `5` | `Identity` | Advances watermarks from the maximum `$identity` value of `@Param1` |
| `6` | `IdentityBack1000Rows` | Like `Identity`, but rewinds the lower bound 1,000 rows behind the previous maximum |
| `7` | `Field` | Advances watermarks from the maximum value of column `@Param2` on `@Param1` |
| `8` | `RealTime` | Marks initialization complete and sets `@Param4` to `sysutcdatetime()` |
| `9` | `RowVersionAndBigIntDate` | Combines `rowversion` watermarks with an hourly `bigint`-encoded date window in `@Param5`–`@Param6` |
| `10` | `Back5MinuteForward1Hour` | Tracks a `datetime2(7)` column `@Param2` on `@Param1` with a 5-minute lookback (`@Param5`) and 1-hour lookahead (`@Param6`) |

## Constraints and operational limits

- **Primary key and unique constraint**: `PK_z_SyncFilter` on `(FilterID)` and `UQ_z_SyncFilter_Name` on `(Name)`.
- **Referenced by**: `z.SyncConfig.FilterID` (`FK_z_SyncConfig_SyncFilter_FilterID`).

`FilterID` has no sequence or identity default. Filter scripts run dynamically on the source database via `sp_executesql` with `@IsInitializationCompleted bit output` and `@Param1`–`@Param6 sql_variant output`; custom scripts should avoid modifying data and must preserve the expected parameter contract. See [architecture and limitations](../architecture.md) for the parameter contract.
