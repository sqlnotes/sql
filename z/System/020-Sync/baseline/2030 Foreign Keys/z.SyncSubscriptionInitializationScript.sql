if not exists (select * from sys.foreign_keys where parent_object_id = object_id('z.SyncSubscriptionInitializationScript') and name = 'FK_z_SyncSubscriptionInitializationScript_SyncPublication_PublicationID')
	alter table z.SyncSubscriptionInitializationScript add constraint FK_z_SyncSubscriptionInitializationScript_SyncPublication_PublicationID foreign key (PublicationID) references z.SyncPublication (PublicationID);
if not exists (select * from sys.foreign_keys where parent_object_id = object_id('z.SyncSubscriptionInitializationScript') and name = 'FK_z_SyncSubscriptionInitializationScript_SyncConfig_ConfigID')
	alter table z.SyncSubscriptionInitializationScript add constraint FK_z_SyncSubscriptionInitializationScript_SyncConfig_ConfigID foreign key (ConfigID) references z.SyncConfig (ConfigID);
go
