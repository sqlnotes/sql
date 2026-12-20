/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/baseline/2030%20Foreign%20Keys/z.SyncPublication.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/docs/reference/z.SyncPublication.md

Creates foreign key constraints for z.SyncPublication.
*/
if not exists (select * from sys.foreign_keys where parent_object_id = object_id('z.SyncPublication') and name = 'FK_z_SyncPublication_SyncConnection_SourceConnectionID')
	alter table z.SyncPublication add constraint FK_z_SyncPublication_SyncConnection_SourceConnectionID foreign key (SourceConnectionID) references z.SyncConnection (ConnectionID);
if not exists (select * from sys.foreign_keys where parent_object_id = object_id('z.SyncPublication') and name = 'FK_z_SyncPublication_SyncConnection_TargetConnectionID')
	alter table z.SyncPublication add constraint FK_z_SyncPublication_SyncConnection_TargetConnectionID foreign key (TargetConnectionID) references z.SyncConnection (ConnectionID);
go
