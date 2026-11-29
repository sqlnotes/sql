if object_id('z.SyncProgress', 'U') is null
begin
	create table z.SyncProgress
	(
		ConfigID int not null,
		Param1 sql_variant,
		Param2 sql_variant,
		Param3 sql_variant,
		Param4 sql_variant,
		SourceSessionID int,
		TargetSessionID int,
		ClientHostName nvarchar(128),
		ClientHostID int,
		IsInitializationCompleted bit not null constraint DF_z_SyncProgress_IsInitializationCompleted default (0),
		BatchCount int,
		RowsInBatch int,
		TotalRows bigint,
		StartDate datetime2(7) not null,
		EndDate datetime2(7),
		SyncHistoryID bigint,
		ApplicationName varchar(128),
		LoginName varchar(128),
		RowVersion rowversion not null,
		constraint PK_z_SyncProgress primary key clustered (ConfigID),
		index IX_z_SyncProgress_RowVersion nonclustered (RowVersion)
	);
end
go
