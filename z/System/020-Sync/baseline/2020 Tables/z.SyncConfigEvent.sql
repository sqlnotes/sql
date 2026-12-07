if object_id('z.SyncConfigEvent', 'U') is null
begin
	create table z.SyncConfigEvent
	(
		ConfigID int not null,
		ExecutionSide varchar(10) not null,
		EventType varchar(20) not null,
		Script nvarchar(max) not null,
		constraint PK_z_SyncConfigEvent primary key (ConfigID, ExecutionSide, EventType),
		constraint CK_z_SyncConfigEvent_ExecutionSide check (ExecutionSide in ('Controller', 'Source', 'Target')),
		constraint CK_z_SyncConfigEvent_EventType check (EventType in ('PreExecution', 'PreBatch', 'PostBatch', 'PostExecution'))
	);
end
go
