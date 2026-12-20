/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/baseline/2030%20Foreign%20Keys/z.SyncConfigEvent.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/docs/reference/z.SyncConfigEvent.md

Creates foreign key constraints for z.SyncConfigEvent.
*/
if not exists (select * from sys.foreign_keys where parent_object_id = object_id('z.SyncConfigEvent') and name = 'FK_z_SyncConfigEvent_SyncConfig_ConfigID')
	alter table z.SyncConfigEvent add constraint FK_z_SyncConfigEvent_SyncConfig_ConfigID foreign key (ConfigID) references z.SyncConfig (ConfigID);
go
