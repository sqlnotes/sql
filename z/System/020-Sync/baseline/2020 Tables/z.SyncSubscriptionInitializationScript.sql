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
