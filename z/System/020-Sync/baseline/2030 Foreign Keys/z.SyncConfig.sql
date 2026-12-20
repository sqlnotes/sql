/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/baseline/2030%20Foreign%20Keys/z.SyncConfig.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/docs/reference/z.SyncConfig.md

Creates foreign key constraints for z.SyncConfig.
*/
if not exists (select * from sys.foreign_keys where parent_object_id = object_id('z.SyncConfig') and name = 'FK_z_SyncConfig_SyncPublication_PublicationID')
	alter table z.SyncConfig add constraint FK_z_SyncConfig_SyncPublication_PublicationID foreign key (PublicationID) references z.SyncPublication (PublicationID);
if not exists (select * from sys.foreign_keys where parent_object_id = object_id('z.SyncConfig') and name = 'FK_z_SyncConfig_SyncFilter_FilterID')
	alter table z.SyncConfig add constraint FK_z_SyncConfig_SyncFilter_FilterID foreign key (FilterID) references z.SyncFilter (FilterID);
go
