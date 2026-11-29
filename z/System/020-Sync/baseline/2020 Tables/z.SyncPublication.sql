if object_id('z.SyncPublication', 'U') is null
begin
	create table z.SyncPublication
	(
		PublicationID int not null constraint DF_z_SyncPublication_PublicationID default (next value for z.SeqInt),
		Name nvarchar(128) not null,
		Description nvarchar(max),
		SourceConnectionID int,
		TargetConnectionID int,
		MaxInitializationTasks int not null constraint DF_z_SyncPublication_MaxInitializationTasks default ((3)),
		MaxIncrementalTasks int not null constraint DF_z_SyncPublication_MaxIncrementalTasks default ((3)),
		SyncIntervalInSecond int not null constraint DF_z_SyncPublication_SyncIntervalInSecond default ((30)),
		IsActive bit constraint DF_z_SyncPublication_IsActive default ((1)),
		constraint PK_z_SyncPublication primary key (PublicationID),
		index IX_z_SyncPublication_Name unique (Name),
		constraint CK_z_SyncPublication_Name check (datalength(Name) = datalength(trim(Name)) and Name <> ''),
		constraint CK_z_SyncPublication_SyncIntervalInSecond check (SyncIntervalInSecond >= 0)
	);
end
go
