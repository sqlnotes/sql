/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/baseline/2030%20Foreign%20Keys/z.SyncSubscriptionInitializationScript.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/docs/reference/z.SyncSubscriptionInitializationScript.md

Creates foreign key constraints for z.SyncSubscriptionInitializationScript.
*/
if not exists (select * from sys.foreign_keys where parent_object_id = object_id('z.SyncSubscriptionInitializationScript') and name = 'FK_z_SyncSubscriptionInitializationScript_SyncPublication_PublicationID')
	alter table z.SyncSubscriptionInitializationScript add constraint FK_z_SyncSubscriptionInitializationScript_SyncPublication_PublicationID foreign key (PublicationID) references z.SyncPublication (PublicationID);
if not exists (select * from sys.foreign_keys where parent_object_id = object_id('z.SyncSubscriptionInitializationScript') and name = 'FK_z_SyncSubscriptionInitializationScript_SyncConfig_ConfigID')
	alter table z.SyncSubscriptionInitializationScript add constraint FK_z_SyncSubscriptionInitializationScript_SyncConfig_ConfigID foreign key (ConfigID) references z.SyncConfig (ConfigID);
go
