if not exists (select * from sys.foreign_keys where parent_object_id = object_id('z.SyncConfigEvent') and name = 'FK_z_SyncConfigEvent_SyncConfig_ConfigID')
	alter table z.SyncConfigEvent add constraint FK_z_SyncConfigEvent_SyncConfig_ConfigID foreign key (ConfigID) references z.SyncConfig (ConfigID);
go
