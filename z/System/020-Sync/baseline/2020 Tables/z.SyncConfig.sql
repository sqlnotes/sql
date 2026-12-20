/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/baseline/2020%20Tables/z.SyncConfig.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/docs/reference/z.SyncConfig.md

Defines per-table or custom ETL Sync config definitions, scripts, filter parameters, target object, batch size, and interleaved delta interval.
*/
if object_id('z.SyncConfig', 'U') is null
begin
	create table z.SyncConfig
	(
		ConfigID int not null constraint DF_z_SyncConfig_ConfigID default (next value for z.SeqSyncConfig),
		PublicationID int not null,
		Name nvarchar(300) not null,
		Description nvarchar(max),
		InitializationScript nvarchar(max),
		FilterID int not null,
		FilteredScript nvarchar(max) not null,
		Param1 sql_variant,
		Param2 sql_variant,
		TargetObject nvarchar(256) not null,
		BatchSize int not null constraint DF_z_SyncConfig_BatchSize default ((1500)),
		InitDeltaIntervalInSecond int not null constraint DF_z_SyncConfig_InitDeltaIntervalInSecond default ((0)),
		IsActive bit not null constraint DF_z_SyncConfig_IsActive default ((1)),
		constraint PK_z_SyncConfig primary key (ConfigID),
		index IX_z_SyncConfig_PublicationID (PublicationID),
		constraint UQ_z_SyncConfig_Name unique (Name),
		constraint CK_z_SyncConfig_Name check (datalength(Name) = datalength(trim(Name)) and Name <> N''),
		constraint CK_z_SyncConfig_TargetObject check (len(trim(TargetObject)) > 0),
		constraint CK_z_SyncConfig_InitDeltaIntervalInSecond check (InitDeltaIntervalInSecond >= 0)
	);
end
go
