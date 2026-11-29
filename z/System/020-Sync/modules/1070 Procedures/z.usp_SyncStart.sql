create or alter procedure z.usp_SyncStart
(
	@ConfigID int,
	@SQL nvarchar(max) = null output,
	@SQL1 nvarchar(max) = null output,
	@SourceSessionID int = null,
	@TargetSessionID int = null,
	@ClientHostName nvarchar(128) = null,
	@ClientHostID int = null
)
as
begin
	set nocount, xact_abort on;

	declare @FilterName nvarchar(128), @SourceTable nvarchar(256), @SourceDatabaseName sysname,
			@StartDate datetime2(7) = sysdatetime(), @IsLocalSource bit;
	select	@FilterName = f.Name, @SourceTable = c.SourceTable, @SourceDatabaseName = sc.DatabaseName,
			@IsLocalSource = iif(sc.ConnectionString is null, 1, 0)
	from z.SyncConfig c
		inner join z.SyncFilter f on f.FilterID = c.SyncFilterID
		left join z.SyncPublication p on p.PublicationID = c.PublicationID
		left join z.SyncConnection sc on sc.ConnectionID = p.SourceConnectionID
	where c.ConfigID = @ConfigID and c.IsActive = 1
		and (c.PublicationID is null or p.IsActive = 1);
	if @@rowcount = 0
		throw 50000, 'Could not find an active Sync config.', 1;

	exec z.usp_UpdateSyncProgress @ConfigID = @ConfigID, @StartDate = @StartDate,
								@SourceSessionID = @SourceSessionID, @TargetSessionID = @TargetSessionID,
								@ClientHostName = @ClientHostName, @ClientHostID = @ClientHostID;

	select @SQL = null, @SQL1 = null;
	if @SourceTable is not null and @FilterName = N'ChangeTracking'
		exec z.usp_SyncEnableChangeTracking @ServerName = null, @DatabaseName = @SourceDatabaseName, @TableName = @SourceTable,
											@SQL = @SQL output, @SQL1 = @SQL1 output, @ExecuteSQL = @IsLocalSource;
	else if @SourceTable is not null and @FilterName = N'ChangeDataCapture'
		exec z.usp_SyncEnableChangeDataCapture @DatabaseName = @SourceDatabaseName, @TableName = @SourceTable,
												@SQL = @SQL output, @SQL1 = @SQL1 output, @ExecuteSQL = @IsLocalSource;
	if @IsLocalSource = 1
		select @SQL = null, @SQL1 = null;
end
go
