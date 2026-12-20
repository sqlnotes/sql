/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/baseline/2020%20Tables/z.SyncFilter.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/docs/reference/z.SyncFilter.md

Stores Sync watermark and initialization filter scripts.
*/
if object_id('z.SyncFilter', 'U') is null
begin
	create table z.SyncFilter
	(
		FilterID int not null,
		Name nvarchar(128) not null,
		Script nvarchar(max) not null,
		constraint PK_z_SyncFilter primary key (FilterID),
		constraint UQ_z_SyncFilter_Name unique (Name)
	);
end
go
