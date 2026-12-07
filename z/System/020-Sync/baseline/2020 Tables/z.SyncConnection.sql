if object_id('z.SyncConnection', 'U') is null
begin
	create table z.SyncConnection
	(
		ConnectionID int not null,
		Name nvarchar(128) not null,
		ConnectionString nvarchar(max),
		DatabaseName sysname null,
		Description nvarchar(max),
		IsActive bit not null constraint DF_z_SyncConnection_IsActive default (1),
		constraint PK_z_SyncConnection primary key (ConnectionID),
		constraint UQ_z_SyncConnection_Name unique (Name),
		constraint CK_z_SyncConnection_Name check (datalength(Name) = datalength(trim(Name)) and Name <> ''),
		constraint CK_z_SyncConnection_ConnectionString check (len(trim(ConnectionString)) > 0),
		constraint CK_z_SyncConnection_DatabaseName check (len(trim(DatabaseName)) > 0),
		constraint CK_z_SyncConnection_Endpoint check ((ConnectionID = 1 and ConnectionString is null and DatabaseName is null) or (ConnectionID <> 1 and (ConnectionString is not null or DatabaseName is not null)))
	);
end
go
