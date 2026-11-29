if object_id('z.SyncConfig', 'U') is null
begin
	create table z.SyncConfig
	(
		ConfigID int not null constraint DF_z_SyncConfig_ConfigID default (next value for z.SeqInt),
		PublicationID int,
		Name varchar(128) not null,
		Description nvarchar(max),
		InitializationQuery nvarchar(max),
		SyncFilterID int not null,
		FilteredQuery nvarchar(max) not null,
		SourceTable nvarchar(256),
		FilterField nvarchar(128),
		TargetObject nvarchar(256) not null,
		TargetObjectFieldList nvarchar(max) not null,
		BatchSize int not null constraint DF_z_SyncConfig_BatchSize default ((1500)),
		IsActive bit not null constraint DF_z_SyncConfig_IsActive default ((1)),
		constraint PK_z_SyncConfig primary key (ConfigID),
		index IX_z_SyncConfig_PublicationID (PublicationID),
		constraint UQ_z_SyncConfig_Name unique (Name)
	);
end
go
