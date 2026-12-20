# z.TraceFileAutoGrow

[Monitoring](../readme.md) | [Reference](readme.md) | [Source](../../baseline/2020%20Tables/z.TraceFileAutoGrow.sql)

## Purpose and behavior

Stores database data-file and log-file auto-growth events captured by the Monitoring SQL Trace preset in [z.usp_CollectTrace](z.usp_CollectTrace.md). Join on `TraceSequence` to [z.TraceFileAutoGrowActiveSessions](z.TraceFileAutoGrowActiveSessions.md) to inspect requests running when the file-growth callback ran.

## Columns and defaults

| Column | Type | Required | Default and meaning |
| --- | --- | --- | --- |
| TraceSequence | bigint | Yes | Time-prefixed `z.SeqGeneralID` (`DF_z_TraceFileAutoGrow_TraceSequence`); primary key and partition key |
| EventID | int | Yes | SQL Trace event ID |
| EventName | nvarchar(128) | Yes | SQL Trace event name (for example, `Data File Auto Grow` or `Log File Auto Grow`) |
| DatabaseID | int | No | Database ID |
| DatabaseName | nvarchar(512) | No | Database name |
| FileName | nvarchar(512) | No | Logical file name that grew |
| IntegerData | int | No | Growth size in 8-KB pages (native SQL Trace unit) |
| Duration | bigint | No | Auto-growth duration in microseconds |
| StartTime | datetime | No | Event start time |
| EndTime | datetime | No | Event end time |
| SPID | int | No | Session ID that triggered growth |
| LoginName | nvarchar(512) | No | SQL Server login name |
| HostName | nvarchar(512) | No | Client host name |
| ApplicationName | nvarchar(512) | No | Client application name |
| Additional SQL Trace columns | various | No | Nullable standard SQL Trace columns (`TextData`, `BinaryData`, `TransactionID`, `LineNumber`, `NTUserName`, `NTDomainName`, `ClientProcessID`, `Reads`, `Writes`, `CPU`, `Permissions`, `Severity`, `EventSubClass`, `ObjectID`, `Success`, `IndexID`, `ServerName`, `EventClass`, `ObjectType`, `NestLevel`, `State`, `Error`, `Mode`, `Handle`, `ObjectName`, `OwnerName`, `RoleName`, `TargetUserName`, `DBUserName`, `LoginSid`, `TargetLoginName`, `TargetLoginSid`, `ColumnPermissions`, `LinkedServerName`, `ProviderName`, `MethodName`, `RowCounts`, `RequestID`, `XactSequence`, `EventSequence`, `BigintData1`, `BigintData2`, `GUID`, `IntegerData2`, `ObjectID2`, `Type`, `OwnerID`, `ParentName`, `IsSystem`, `Offset`, `SourceDatabaseID`, `SqlHandle`, `SessionLoginName`, `PlanHandle`, `GroupID`); see linked SQL source for exact types |

## Constraints and operational limits

- **Primary key and storage**: `PK_z_TraceFileAutoGrow` on `(TraceSequence)` with `DATA_COMPRESSION = PAGE` on `PS_SchemaZPartitionGeneric(TraceSequence)`.
- **Foreign keys**: None; diagnostic rows remain available after the underlying trace closes.
- **Units**: `Duration` is in microseconds; other metrics retain standard SQL Trace units.
