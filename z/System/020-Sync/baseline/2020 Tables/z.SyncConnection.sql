if object_id('z.SyncConnection', 'U') is null
begin
	create table z.SyncConnection
	(
		ConnectionID int not null,
		Name nvarchar(128) not null,
		ConnectionString nvarchar(max),
		DatabaseName sysname null,
		Description nvarchar(max),
		constraint PK_z_SyncConnection primary key (ConnectionID),
		constraint UQ_z_SyncConnection_Name unique (Name),
		constraint CK_z_SyncConnection_Name check (datalength(Name) = datalength(trim(Name)) and Name <> ''),
		constraint CK_z_SyncConnection_ConnectionString check (len(trim(ConnectionString)) > 0)
	);
end
go
