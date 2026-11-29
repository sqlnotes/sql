create or alter procedure z.usp_SyncGetConfig
(
	@ConfigID int
)
as
begin
	set nocount on;

	select	c.ConfigID, c.PublicationID, p.SourceConnectionID, sc.ConnectionString SourceConnectionString,
			sc.DatabaseName SourceDatabaseName, p.TargetConnectionID, tc.ConnectionString, tc.DatabaseName TargetDatabaseName,
			c.Description, c.TargetObject, c.BatchSize, g.Param1, g.Param2, g.Param3, g.Param4,
			isnull(g.IsInitializationCompleted, 0) IsInitializationCompleted,
			c.SyncFilterID, f.Name FilterName, f.Script FilterScript, c.SourceTable, c.FilterField,
			c.InitializationQuery, c.FilteredQuery
	from z.SyncConfig c
		inner join z.SyncFilter f on f.FilterID = c.SyncFilterID
		left join z.SyncPublication p on p.PublicationID = c.PublicationID
		left join z.SyncConnection sc on sc.ConnectionID = p.SourceConnectionID
		left join z.SyncConnection tc on tc.ConnectionID = p.TargetConnectionID
		left join z.SyncProgress g on g.ConfigID = c.ConfigID
	where c.ConfigID = @ConfigID and c.IsActive = 1
		and (c.PublicationID is null or p.IsActive = 1);
	if @@rowcount = 0
		throw 50000, 'Could not find an active Sync config.', 1;

	select replace(replace(replace(trim(s.value), '[', ''), ']', ''), '"', '') FieldName
	from z.SyncConfig c
		cross apply string_split(c.TargetObjectFieldList, ',') s
	where c.ConfigID = @ConfigID;
end
go
