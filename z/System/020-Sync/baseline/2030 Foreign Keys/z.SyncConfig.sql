if not exists (select * from sys.foreign_keys where parent_object_id = object_id('z.SyncConfig') and name = 'FK_z_SyncConfig_SyncPublication_PublicationID')
	alter table z.SyncConfig add constraint FK_z_SyncConfig_SyncPublication_PublicationID foreign key (PublicationID) references z.SyncPublication (PublicationID);
if not exists (select * from sys.foreign_keys where parent_object_id = object_id('z.SyncConfig') and name = 'FK_z_SyncConfig_SyncFilter_SyncFilterID')
	alter table z.SyncConfig add constraint FK_z_SyncConfig_SyncFilter_SyncFilterID foreign key (SyncFilterID) references z.SyncFilter (FilterID);
go
