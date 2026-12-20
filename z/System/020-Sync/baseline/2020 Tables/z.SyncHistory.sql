/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/baseline/2020%20Tables/z.SyncHistory.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/docs/reference/z.SyncHistory.md

Stores partitioned Sync run history for successful transfers delivering one or more rows.
*/
if object_id('z.SyncHistory', 'U') is null
begin
	create table z.SyncHistory
	(
		SyncHistoryID bigint not null constraint DF_z_SyncHistory_SyncHistoryID default (datediff_big(second, '19000101', getutcdate()) * 268435456 | next value for z.SeqGeneralID),
		ConfigID int not null,
		Param3 sql_variant,
		Param4 sql_variant,
		Param5 sql_variant,
		Param6 sql_variant,
		TotalRows bigint not null,
		BatchCount int not null,
		StartDate datetime2(7) not null,
		EndDate datetime2(7) not null,
		SourceSessionID int,
		TargetSessionID int,
		HostName nvarchar(128),
		ApplicationName nvarchar(128),
		LoginName nvarchar(128),
		constraint PK_z_SyncHistory primary key (SyncHistoryID) with (data_compression = row) on PS_SchemaZPartitionGeneric(SyncHistoryID),
		index IX_z_SyncHistory_ConfigID_SyncHistoryID (ConfigID, SyncHistoryID) with (data_compression = row) on PS_SchemaZPartitionGeneric(SyncHistoryID)
	) on PS_SchemaZPartitionGeneric(SyncHistoryID);
end
go
