# z.TraceBlockedProcessReport

[Monitoring](../readme.md) | [Reference](readme.md) | [Source](../../baseline/2020%20Tables/z.TraceBlockedProcessReport.sql)

## Purpose and behavior

Stores blocked-process report events captured by the Monitoring SQL Trace preset in [z.usp_CollectTrace](z.usp_CollectTrace.md). Join on `TraceSequence` to [z.TraceBlockedProcessReportActiveSessions](z.TraceBlockedProcessReportActiveSessions.md) to inspect active requests captured when the report callback ran.

## Columns and defaults

| Column | Type | Required | Default and meaning |
| --- | --- | --- | --- |
| TraceSequence | bigint | Yes | Time-prefixed `z.SeqGeneralID` (`DF_z_TraceBlockedProcessReport_TraceSequence`); primary key and partition key |
| EventID | int | Yes | SQL Trace event ID |
| EventName | nvarchar(128) | Yes | SQL Trace event name |
| TextData | nvarchar(max) | No | Blocked-process report XML or event text |
| BinaryData | varbinary(max) | No | Binary event payload |
| DatabaseID | int | No | Database ID |
| TransactionID | bigint | No | Transaction ID |
| LineNumber | int | No | Line number |
| NTUserName | nvarchar(512) | No | Windows user name |
| NTDomainName | nvarchar(512) | No | Windows domain name |
| HostName | nvarchar(512) | No | Client host name |
| ClientProcessID | int | No | Client process ID |
| ApplicationName | nvarchar(512) | No | Client application name |
| LoginName | nvarchar(512) | No | SQL Server login name |
| SPID | int | No | Session ID |
| Duration | bigint | No | Event duration in microseconds |
| StartTime | datetime | No | Event start time |
| EndTime | datetime | No | Event end time |
| Reads | bigint | No | Logical reads |
| Writes | bigint | No | Physical writes |
| CPU | int | No | CPU time in milliseconds |
| DatabaseName | nvarchar(512) | No | Database name |
| ObjectName | nvarchar(512) | No | Object name |
| ServerName | nvarchar(512) | No | SQL Server instance name |
| Additional SQL Trace columns | various | No | Nullable standard SQL Trace columns (`Permissions`, `Severity`, `EventSubClass`, `ObjectID`, `Success`, `IndexID`, `IntegerData`, `EventClass`, `ObjectType`, `NestLevel`, `State`, `Error`, `Mode`, `Handle`, `FileName`, `OwnerName`, `RoleName`, `TargetUserName`, `DBUserName`, `LoginSid`, `TargetLoginName`, `TargetLoginSid`, `ColumnPermissions`, `LinkedServerName`, `ProviderName`, `MethodName`, `RowCounts`, `RequestID`, `XactSequence`, `EventSequence`, `BigintData1`, `BigintData2`, `GUID`, `IntegerData2`, `ObjectID2`, `Type`, `OwnerID`, `ParentName`, `IsSystem`, `Offset`, `SourceDatabaseID`, `SqlHandle`, `SessionLoginName`, `PlanHandle`, `GroupID`); see linked SQL source for exact types |

## Constraints and operational limits

- **Primary key and storage**: `PK_z_TraceBlockedProcessReport` on `(TraceSequence)` with `DATA_COMPRESSION = PAGE` on `PS_SchemaZPartitionGeneric(TraceSequence)`.
- **Foreign keys**: None; diagnostic rows remain available after the underlying trace closes.
- **Units**: `Duration` is in microseconds; other metrics retain standard SQL Trace units.
- **Prerequisites**: Capturing blocked-process reports requires configuring SQL Server's `blocked process threshold (s)` server option; Monitoring installation does not modify that setting.
