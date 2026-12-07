# z.SyncHistory

[Sync](../readme.md) | [Reference](readme.md) | [Source](../../baseline/2020%20Tables/z.SyncHistory.sql)

## Purpose and behavior

Stores partitioned historical run records for successful sync executions that transferred at least one row. Rows are inserted automatically by [z.TRI_SyncProgress](z.TRI_SyncProgress.md) when a [z.SyncProgress](z.SyncProgress.md) row transitions from running (or newly inserted) to completed with no current error and `TotalRows > 0`.

Installation creates the table on the shared partition scheme `PS_SchemaZPartitionGeneric(SyncHistoryID)` with `row` data compression and seeds no rows.

## Columns and defaults

| Column | Type | Required | Default and meaning |
| --- | --- | --- | --- |
| SyncHistoryID | bigint | Yes | `datediff_big(second, '19000101', getutcdate()) * 268435456 \| next value for z.SeqGeneralID` (`DF_z_SyncHistory_SyncHistoryID`); primary key and partitioning column |
| ConfigID | int | Yes | Sync config identifier (no foreign key constraint, so history can be retained independently) |
| Param3 | sql_variant | No | Lower watermark parameter saved for the run |
| Param4 | sql_variant | No | Upper watermark parameter saved for the run |
| Param5 | sql_variant | No | Additional watermark parameter saved for the run |
| Param6 | sql_variant | No | Additional watermark parameter saved for the run |
| TotalRows | bigint | Yes | Total rows transferred during the run |
| BatchCount | int | Yes | Number of batches executed during the run |
| StartDate | datetime2(7) | Yes | Run start timestamp |
| EndDate | datetime2(7) | Yes | Run completion timestamp |
| SourceSessionID | int | No | Source SQL Server session ID (`SPID`) |
| TargetSessionID | int | No | Target SQL Server session ID (`SPID`) |
| HostName | nvarchar(128) | No | Client host name recorded for the run |
| ApplicationName | nvarchar(128) | No | Client application name recorded for the run |
| LoginName | nvarchar(128) | No | Login name recorded for the run |

## Constraints and operational limits

- **Primary key and index**:
  - `PK_z_SyncHistory` on `(SyncHistoryID)` with `data_compression = row` on `PS_SchemaZPartitionGeneric(SyncHistoryID)`.
  - `IX_z_SyncHistory_ConfigID_SyncHistoryID` on `(ConfigID, SyncHistoryID)` with `data_compression = row` on `PS_SchemaZPartitionGeneric(SyncHistoryID)`.
- **No foreign keys**: `ConfigID` does not enforce a foreign key to `z.SyncConfig`, allowing historical audit rows to survive config cleanup and partition maintenance.
- **What is not logged**: Failed runs and zero-row (`TotalRows = 0`) runs are not inserted into `z.SyncHistory` by `z.TRI_SyncProgress`; inspect [z.SyncProgress](z.SyncProgress.md) or [z.v_SyncProgress](z.v_SyncProgress.md) for current failures and empty-run timestamps.

Requires the shared System foundation objects `z.SeqGeneralID` and `PS_SchemaZPartitionGeneric`.
