/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/baseline/2020%20Tables/z.SyncConnection.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/docs/reference/z.SyncConnection.md

Stores reusable local, same-instance, and future remote Sync connection endpoints.
*/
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
