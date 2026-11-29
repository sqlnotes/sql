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
