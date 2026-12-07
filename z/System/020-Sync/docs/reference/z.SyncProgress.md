# z.SyncProgress

[Sync](../readme.md) | [Reference](readme.md) | [Source](../../baseline/2020%20Tables/z.SyncProgress.sql) | [Foreign keys](../../baseline/2030%20Foreign%20Keys/z.SyncProgress.sql)

## Purpose and behavior

Tracks the latest execution state, saved watermarks (`Param3`–`Param6`), initialization flag, row/batch counters, session metadata, and error state for each [z.SyncConfig](z.SyncConfig.md). There is at most one row per `ConfigID`; configs that have never run have no row here and appear as `NotStarted` in [z.v_SyncProgress](z.v_SyncProgress.md).

Installation creates the table when absent and seeds no rows. Runtime updates are written by [z.usp_UpdateSyncProgress](z.usp_UpdateSyncProgress.md). When a run finishes successfully with `TotalRows > 0`, [z.TRI_SyncProgress](z.TRI_SyncProgress.md) archives a copy into [z.SyncHistory](z.SyncHistory.md) and writes the generated `SyncHistoryID` back to `z.SyncProgress`.

## Columns and defaults

| Column | Type | Required | Default and meaning |
| --- | --- | --- | --- |
| ConfigID | int | Yes | Owning config in `z.SyncConfig`; clustered primary key |
| Param3 | sql_variant | No | Saved lower watermark parameter |
| Param4 | sql_variant | No | Saved upper watermark parameter |
| Param5 | sql_variant | No | Saved auxiliary watermark parameter |
| Param6 | sql_variant | No | Saved auxiliary watermark parameter |
| IsInitializationCompleted | bit | Yes | `0` (`DF_z_SyncProgress_IsInitializationCompleted`); `1` once initial load has completed |
| TotalRows | bigint | No | Rows transferred in the current or most recent run |
| BatchCount | int | No | Batches executed in the current or most recent run |
| StartDate | datetime2(7) | Yes | Start timestamp of the current or most recent run |
| EndDate | datetime2(7) | No | Completion timestamp; NULL while the run is in progress |
| SyncHistoryID | bigint | No | Pointer to the `z.SyncHistory` row created by `z.TRI_SyncProgress` for the last non-empty successful run |
| FirstErrorDate | datetime2(7) | No | Timestamp of the first error in the current failure streak; cleared on success |
| CurrentErrorDate | datetime2(7) | No | Timestamp of the most recent error; cleared on success |
| CurrentError | nvarchar(max) | No | Active error message; NULL when the latest run succeeded or is running |
| LastError | nvarchar(max) | No | Most recent error message retained across subsequent runs for troubleshooting |
| ErrorCount | int | No | Consecutive error count; reset when a run succeeds |
| SourceSessionID | int | No | Source SQL Server session ID (`SPID`) |
| TargetSessionID | int | No | Target SQL Server session ID (`SPID`) |
| HostName | nvarchar(128) | No | Client host name |
| ApplicationName | nvarchar(128) | No | Client application name |
| LoginName | nvarchar(128) | No | Login name |

## Constraints and operational limits

- **Primary key**: `PK_z_SyncProgress` clustered on `(ConfigID)`.
- **Foreign key**: `FK_z_SyncProgress_SyncConfig_ConfigID` references `z.SyncConfig(ConfigID)`.
- **Resetting progress**: Deleting a row from `z.SyncProgress` (directly, via `DELETE` on `z.v_SyncProgress`, or via `z.usp_CreateSyncConfig` with `@ClearProgress = 1`) clears saved watermarks and resets `IsInitializationCompleted` so the next run performs an initial load.
- **Trigger side effect**: Inserts and updates fire [z.TRI_SyncProgress](z.TRI_SyncProgress.md), which appends to `z.SyncHistory` and updates `SyncHistoryID` inside the same transaction.
