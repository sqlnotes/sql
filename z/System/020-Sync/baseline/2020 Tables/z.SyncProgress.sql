/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/baseline/2020%20Tables/z.SyncProgress.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/docs/reference/z.SyncProgress.md

Tracks current Sync run status, saved watermarks, initialization flag, and error details.
*/
if object_id('z.SyncProgress', 'U') is null
begin
	create table z.SyncProgress
	(
		ConfigID int not null,
		Param3 sql_variant,
		Param4 sql_variant,
		Param5 sql_variant,
		Param6 sql_variant,
		IsInitializationCompleted bit not null constraint DF_z_SyncProgress_IsInitializationCompleted default (0),
		TotalRows bigint,
		BatchCount int,
		StartDate datetime2(7) not null,
		EndDate datetime2(7),
		SyncHistoryID bigint,
		FirstErrorDate datetime2(7),
		CurrentErrorDate datetime2(7),
		CurrentError nvarchar(max),
		LastError nvarchar(max),
		ErrorCount int,
		SourceSessionID int,
		TargetSessionID int,
		HostName nvarchar(128),
		ApplicationName nvarchar(128),
		LoginName nvarchar(128),
		constraint PK_z_SyncProgress primary key clustered (ConfigID)
	);
end
go
