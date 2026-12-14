# z.v_SyncProgress

[Sync](../readme.md) | [Reference](readme.md) | [Source](../../modules/1020%20Views/z.v_SyncProgress.sql)

## Purpose and output

Provides a single operational view of every [z.SyncConfig](z.SyncConfig.md), joining its publication, filter, source and target connections, and latest [z.SyncProgress](z.SyncProgress.md) state. Use it to monitor active, failed, and unstarted configs, inspect throughput metrics, toggle `IsActive`, or reset progress.

```sql
select ConfigID, Name, PublicationName, Status, IsActive, TotalRows, RowsPerSecond, DurationInSecond, CurrentError
from z.v_SyncProgress
order by PublicationID, ConfigID;
```

Because `z.SyncProgress` is joined with `LEFT JOIN`, configs that have never run still appear with `Status = 'NotStarted'` and `IsInitializationCompleted = 0`.

## Columns

| Column | Source / derivation |
| --- | --- |
| ConfigID, Name, PublicationID | From `z.SyncConfig` |
| PublicationName | `z.SyncPublication.Name` |
| FilterName | `z.SyncFilter.Name` |
| SourceConnectionName | Source `z.SyncConnection.Name` |
| TargetConnectionName | Target `z.SyncConnection.Name` |
| BatchSize | `z.SyncConfig.BatchSize` |
| InitDeltaIntervalInSecond | `z.SyncConfig.InitDeltaIntervalInSecond` |
| SyncIntervalInSecond | `z.SyncPublication.SyncIntervalInSecond` |
| IsActive | Effective activity bit: `c.IsActive & pub.IsActive & sc.IsActive & tc.IsActive` |
| Status | Derived: `'NotStarted'` (`p.ConfigID is null`), `'Running'` (`p.EndDate is null`), `'Failed'` (`p.CurrentError is not null`), else `'Succeeded'` |
| IsInitializationCompleted | `isnull(p.IsInitializationCompleted, 0)` |
| TotalRows, BatchCount | From `z.SyncProgress` |
| RowsPerSecond | `cast(p.TotalRows * 1000.0 / DurationMs as decimal(18, 2))` when `DurationMs > 0`, else NULL |
| SecondPerBatch | `cast(DurationMs / (p.BatchCount * 1000.0) as decimal(18, 3))` when `DurationMs >= 0` and `p.BatchCount > 0`, else NULL |
| StartDate, EndDate | From `z.SyncProgress` |
| DurationInSecond | `DurationMs / 1000` when `DurationMs >= 0`, else NULL, where `DurationMs = datediff_big(millisecond, p.StartDate, isnull(p.EndDate, sysdatetime()))` |
| SyncHistoryID | From `z.SyncProgress` |
| FirstErrorDate, CurrentErrorDate, CurrentError, LastError, ErrorCount | From `z.SyncProgress` |
| Param1, Param2 | Static parameters from `z.SyncConfig` |
| Param3, Param4, Param5, Param6 | Saved watermark parameters from `z.SyncProgress` |
| SourceSessionID, TargetSessionID, HostName, ApplicationName, LoginName | From `z.SyncProgress` |

## Updatability and limits

Updates and deletes on `z.v_SyncProgress` are handled by [z.TRI_v_SyncProgress](z.TRI_v_SyncProgress.md):

- `UPDATE z.v_SyncProgress SET IsActive = ...` updates `z.SyncConfig.IsActive` only (updates to other columns are ignored). Note that effective `IsActive` reported by the view remains `0` if the publication or either connection is inactive.
- `DELETE FROM z.v_SyncProgress WHERE ...` deletes matching rows from `z.SyncProgress` (resetting watermarks and initialization state without deleting `z.SyncConfig`).

`DurationMs` uses `sysdatetime()` for in-progress runs (`EndDate is null`); if `StartDate` was recorded in a different clock or timezone than `sysdatetime()`, `DurationMs` can be negative, which causes `DurationInSecond`, `RowsPerSecond`, and `SecondPerBatch` to return NULL.
