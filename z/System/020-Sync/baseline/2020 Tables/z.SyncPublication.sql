/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/baseline/2020%20Tables/z.SyncPublication.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/docs/reference/z.SyncPublication.md

Groups Sync configs sharing source/target endpoints, concurrency limits, interval, and source isolation level.
*/
if object_id('z.SyncPublication', 'U') is null
begin
	create table z.SyncPublication
	(
		PublicationID int not null constraint DF_z_SyncPublication_PublicationID default (next value for z.SeqSyncPublication),
		Name nvarchar(128) not null,
		Description nvarchar(max),
		SourceConnectionID int not null,
		SourceTransactionIsolationLevel varchar(32) not null constraint DF_z_SyncPublication_SourceTransactionIsolationLevel default ('read uncommitted'),
		TargetConnectionID int not null,
		MaxInitializationTasks int not null constraint DF_z_SyncPublication_MaxInitializationTasks default ((3)),
		MaxIncrementalTasks int not null constraint DF_z_SyncPublication_MaxIncrementalTasks default ((3)),
		SyncIntervalInSecond int not null constraint DF_z_SyncPublication_SyncIntervalInSecond default ((30)),
		IsActive bit not null constraint DF_z_SyncPublication_IsActive default ((1)),
		constraint PK_z_SyncPublication primary key (PublicationID),
		index IX_z_SyncPublication_Name unique (Name),
		constraint CK_z_SyncPublication_Name check (datalength(Name) = datalength(trim(Name)) and Name <> ''),
		constraint CK_z_SyncPublication_SourceTransactionIsolationLevel check (SourceTransactionIsolationLevel collate Latin1_General_100_CI_AS in ('read uncommitted', 'read committed', 'repeatable read', 'snapshot', 'serializable')),
		constraint CK_z_SyncPublication_MaxInitializationTasks check (MaxInitializationTasks > 0),
		constraint CK_z_SyncPublication_MaxIncrementalTasks check (MaxIncrementalTasks > 0),
		constraint CK_z_SyncPublication_SyncIntervalInSecond check (SyncIntervalInSecond >= 0)
	);
end
go
