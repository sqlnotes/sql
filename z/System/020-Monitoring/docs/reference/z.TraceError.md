# z.TraceError

[Monitoring](../readme.md) | [Reference](readme.md) | [Source](../../baseline/2020%20Tables/z.TraceError.sql)

## Purpose and behavior

Stores SQL error events captured by the Monitoring SQL Trace preset in [z.usp_CollectTrace](z.usp_CollectTrace.md). Query stored rows after collection to investigate errors that are no longer visible in live requests.

## Columns and defaults

| Column | Type | Required | Default and meaning |
| --- | --- | --- | --- |
| TraceSequence | bigint | Yes | Time-prefixed `z.SeqGeneralID` (`DF_z_TraceError_TraceSequence`); primary key and partition key |
| EventID | int | Yes | SQL Trace event ID |
| EventName | nvarchar(128) | Yes | SQL Trace event name |
| TextData | nvarchar(max) | No | Error message or SQL text |
| Error | int | No | SQL Server error number |
| Severity | int | No | Error severity |
| State | int | No | Error state |
| DatabaseID | int | No | Database ID |
| DatabaseName | nvarchar(512) | No | Database name |
| SPID | int | No | Session ID |
| LoginName | nvarchar(512) | No | SQL Server login name |
| HostName | nvarchar(512) | No | Client host name |
| ApplicationName | nvarchar(512) | No | Client application name |
| StartTime | datetime | No | Event start time |
| EndTime | datetime | No | Event end time |
| Duration | bigint | No | Event duration in microseconds, when populated |
| Additional SQL Trace columns | various | No | Nullable standard SQL Trace columns (`BinaryData`, `TransactionID`, `LineNumber`, `NTUserName`, `NTDomainName`, `ClientProcessID`, `Reads`, `Writes`, `CPU`, `Permissions`, `EventSubClass`, `ObjectID`, `Success`, `IndexID`, `IntegerData`, `ServerName`, `EventClass`, `ObjectType`, `NestLevel`, `Mode`, `Handle`, `ObjectName`, `FileName`, `OwnerName`, `RoleName`, `TargetUserName`, `DBUserName`, `LoginSid`, `TargetLoginName`, `TargetLoginSid`, `ColumnPermissions`, `LinkedServerName`, `ProviderName`, `MethodName`, `RowCounts`, `RequestID`, `XactSequence`, `EventSequence`, `BigintData1`, `BigintData2`, `GUID`, `IntegerData2`, `ObjectID2`, `Type`, `OwnerID`, `ParentName`, `IsSystem`, `Offset`, `SourceDatabaseID`, `SqlHandle`, `SessionLoginName`, `PlanHandle`, `GroupID`); see linked SQL source for exact types |

## Constraints and operational limits

- **Primary key and storage**: `PK_z_TraceError` on `(TraceSequence)` with `DATA_COMPRESSION = PAGE` on `PS_SchemaZPartitionGeneric(TraceSequence)`.
- **Foreign keys**: None; diagnostic rows remain available after the underlying trace closes.
- **Units**: Metrics retain standard SQL Trace units (`Duration` in microseconds when present).
