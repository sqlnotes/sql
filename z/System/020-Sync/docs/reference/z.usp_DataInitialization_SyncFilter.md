# z.usp_DataInitialization_SyncFilter

[Sync](../readme.md) | [Reference](readme.md) | [Source](../../modules/1070%20Procedures/z.usp_DataInitialization_SyncFilter.sql)

## Purpose and behavior

Seeds the 10 built-in filter definitions in `z.SyncFilter`. Each filter stores a T-SQL script evaluated against the source database (via `z.usp_SyncEvaluateFilter`) to compute watermark or window parameters (`@Param3` through `@Param6`) and `@IsInitializationCompleted` before a sync run.

Built-in filters seeded by `FilterID`:

| FilterID | Name | Behavior |
|---|---|---|
| 1 | `RowVersion` | Captures `min_active_rowversion()` (capped at `0x7FFFFFFFFFFFFFFF` when `0x8000000000000000`, otherwise decremented by 1) into `@Param4` and carries the previous `@Param4` into `@Param3` after initialization. |
| 2 | `ChangeTracking` | Reads `change_tracking_current_version()` and `change_tracking_min_valid_version(object_id(@Param1))` to advance `@Param3` and `@Param4`. If the saved watermark falls below `change_tracking_min_valid_version` (for example after retention expiry or source table truncation), clamps `@Param3` up to the minimum valid version without raising an error; monitoring retention and deciding when to re-initialize is the caller's responsibility. |
| 3 | `ChangeDataCapture` | Resolves capture instance `SchemaZSync_<schema>_<table>` in `cdc.change_tables` (throws error `50000` if missing) and computes LSN bounds in `@Param3` and `@Param4`. If `cdc.change_tables.start_lsn` advances past the incremented saved watermark, clamps `@Param3` up to `start_lsn` without raising an error; monitoring CDC retention is the caller's responsibility. |
| 4 | `Snapshot` | Forces `@IsInitializationCompleted = 0` on every run so full initialization repeats. |
| 5 | `Identity` | Reads the current maximum `$identity` value on `@Param1` and advances `@Param3` and `@Param4`. |
| 6 | `IdentityBack1000Rows` | Reads the current maximum `$identity` on `@Param1` and rewinds `@Param3` by 1000 rows behind the saved `@Param4`. |
| 7 | `Field` | Reads the current maximum value of column `@Param2` on table `@Param1` and advances `@Param3` and `@Param4`. |
| 8 | `RealTime` | Sets `@IsInitializationCompleted = 1` and `@Param4 = sysutcdatetime()`. |
| 9 | `RowVersionAndBigIntDate` | Combines `min_active_rowversion()` in `@Param3`/`@Param4` with a sliding 1-hour encoded `bigint` date window in `@Param5`/`@Param6`. |
| 10 | `Back5MinuteForward1Hour` | Reads the maximum `datetime2(7)` value of column `@Param2` on `@Param1` into `@Param4` and sets a padded window (`@Param5 = @Param3 - 5 min`, `@Param6 = @Param4 + 1 hr`). |

The procedure is idempotent: existing rows matching `FilterID` are not overwritten.

## Parameters and defaults

None.

## Results and side effects

No result set. Executes a `MERGE ... WITH (HOLDLOCK)` into `z.SyncFilter` matching on `FilterID`, inserting only built-in rows that do not yet exist.

## Transactions, permissions, and limits

Sets `nocount, xact_abort on`. Runs as a single atomic `MERGE` statement with `HOLDLOCK` and starts no explicit transaction. Safe to run repeatedly; any manual customizations to existing built-in filter rows are preserved.

Requires `SELECT` and `INSERT` permissions on `z.SyncFilter`.

## Example

```sql
exec z.usp_DataInitialization_SyncFilter;
```

## Dependencies

`z.SyncFilter`.
