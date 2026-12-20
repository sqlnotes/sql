# z.TraceLongRunningQuery

[Monitoring](../readme.md) | [Reference](readme.md) | [Source](../../baseline/2020%20Tables/z.TraceLongRunningQuery.sql)

## Purpose and behavior

Stores slow-query completion events captured by the Monitoring SQL Trace preset in [z.usp_CollectTrace](z.usp_CollectTrace.md) (duration greater than 1.3 seconds). Query rows directly for individual executions, or aggregate duration buckets over time with [z.fn_TraceLongRunningQueryByDay](z.fn_TraceLongRunningQueryByDay.md) and [z.fn_TraceLongRunningQueryByHour](z.fn_TraceLongRunningQueryByHour.md).

## Columns and defaults

| Column | Type | Required | Default and meaning |
| --- | --- | --- | --- |
| TraceSequence | bigint | Yes | Time-prefixed `z.SeqGeneralID` (`DF_z_TraceLongRunningQuery_TraceSequence`); primary key and partition key |
| EventID | int | Yes | SQL Trace event ID |
| EventName | nvarchar(128) | Yes | SQL Trace event name |
| TextData | nvarchar(max) | No | Captured SQL batch or RPC text |
| Duration | bigint | No | Execution duration in microseconds |
| CPU | int | No | CPU time in milliseconds |
| Reads | bigint | No | Logical reads |
| Writes | bigint | No | Physical writes |
| RowCounts | bigint | No | Rows returned or affected |
| StartTime | datetime | No | Execution start time |
| EndTime | datetime | No | Execution end time |
| DatabaseID | int | No | Database ID |
| DatabaseName | nvarchar(512) | No | Database name |
| ObjectName | nvarchar(512) | No | Object name |
| SPID | int | No | Session ID |
| LoginName | nvarchar(512) | No | SQL Server login name |
| HostName | nvarchar(512) | No | Client host name |
| ApplicationName | nvarchar(512) | No | Client application name |
| Additional SQL Trace columns | various | No | Nullable standard SQL Trace columns (`BinaryData`, `TransactionID`, `LineNumber`, `NTUserName`, `NTDomainName`, `ClientProcessID`, `Permissions`, `Severity`, `EventSubClass`, `ObjectID`, `Success`, `IndexID`, `IntegerData`, `ServerName`, `EventClass`, `ObjectType`, `NestLevel`, `State`, `Error`, `Mode`, `Handle`, `FileName`, `OwnerName`, `RoleName`, `TargetUserName`, `DBUserName`, `LoginSid`, `TargetLoginName`, `TargetLoginSid`, `ColumnPermissions`, `LinkedServerName`, `ProviderName`, `MethodName`, `RequestID`, `XactSequence`, `EventSequence`, `BigintData1`, `BigintData2`, `GUID`, `IntegerData2`, `ObjectID2`, `Type`, `OwnerID`, `ParentName`, `IsSystem`, `Offset`, `SourceDatabaseID`, `SqlHandle`, `SessionLoginName`, `PlanHandle`, `GroupID`); see linked SQL source for exact types |

## Constraints and operational limits

- **Primary key and storage**: `PK_z_TraceLongRunningQuery` on `(TraceSequence)` with `DATA_COMPRESSION = PAGE` on `PS_SchemaZPartitionGeneric(TraceSequence)`.
- **Foreign keys**: None; diagnostic rows remain available after the underlying trace closes.
- **Units**: `Duration` is in microseconds; `CPU` is in milliseconds; other metrics retain standard SQL Trace units.
