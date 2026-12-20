/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/baseline/2020%20Tables/z.SyncSubscriptionInitializationScript.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/docs/reference/z.SyncSubscriptionInitializationScript.md

Stores ordered additive target DDL scripts for idempotent Sync deployment and schema evolution.
*/
if object_id('z.SyncSubscriptionInitializationScript', 'U') is null
begin
	create table z.SyncSubscriptionInitializationScript
	(
		PublicationID int not null,
		ConfigID int not null,
		ScriptOrder int not null,
		Script nvarchar(max) not null,
		constraint PK_z_SyncSubscriptionInitializationScript primary key clustered (PublicationID, ConfigID, ScriptOrder),
		index IX_z_SyncSubscriptionInitializationScript_ConfigID nonclustered (ConfigID)
	);
end
go
