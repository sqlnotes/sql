create or alter procedure z.usp_SyncEvaluateFilter
(
	@ConfigID int,
	@Param1 sql_variant output,
	@Param2 sql_variant output,
	@Param3 sql_variant output,
	@Param4 sql_variant output,
	@ShouldInitialize bit output
)
as
begin
	set nocount, xact_abort on;

	declare @PublicationID int, @SourceTable nvarchar(256), @FilterField nvarchar(128),
			@SourceDatabaseName sysname, @SourceConnectionString nvarchar(max), @Script nvarchar(max);
	select	@PublicationID = c.PublicationID, @SourceTable = c.SourceTable, @FilterField = c.FilterField,
			@SourceDatabaseName = sc.DatabaseName, @SourceConnectionString = sc.ConnectionString, @Script = f.Script,
			@Param1 = g.Param1, @Param2 = g.Param2, @Param3 = g.Param3,
			@Param4 = g.Param4, @ShouldInitialize = null
	from z.SyncConfig c
		inner join z.SyncFilter f on f.FilterID = c.SyncFilterID
		left join z.SyncPublication p on p.PublicationID = c.PublicationID
		left join z.SyncConnection sc on sc.ConnectionID = p.SourceConnectionID
		left join z.SyncProgress g on g.ConfigID = c.ConfigID
	where c.ConfigID = @ConfigID and c.IsActive = 1
		and (c.PublicationID is null or p.IsActive = 1);
	if @@rowcount = 0
		throw 50000, 'An active Sync config and its filter are required.', 1;
	if @SourceConnectionString is not null
		throw 50000, 'The Sync application must run the filter on the remote source connection.', 1;

	declare @Procedure nvarchar(300) = quotename(isnull(@SourceDatabaseName, db_name())) + N'.sys.sp_executesql',
			@Parameters nvarchar(max) = N'@PublicationID int, @ConfigID int, @SourceTable nvarchar(256), @FilterField nvarchar(128),
	@Param1 sql_variant output, @Param2 sql_variant output, @Param3 sql_variant output,
	@Param4 sql_variant output, @ShouldInitialize bit output';
	exec @Procedure @Script, @Parameters,
					@PublicationID = @PublicationID, @ConfigID = @ConfigID, @SourceTable = @SourceTable, @FilterField = @FilterField,
					@Param1 = @Param1 output, @Param2 = @Param2 output, @Param3 = @Param3 output,
					@Param4 = @Param4 output, @ShouldInitialize = @ShouldInitialize output;
end
go
