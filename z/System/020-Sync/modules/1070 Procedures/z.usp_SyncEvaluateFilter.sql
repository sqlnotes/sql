/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/modules/1070%20Procedures/z.usp_SyncEvaluateFilter.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/docs/reference/z.usp_SyncEvaluateFilter.md

Runs a Sync config's z.SyncFilter.Script on the same-instance source database and outputs updated parameters.
*/
create or alter procedure z.usp_SyncEvaluateFilter
(
	@ConfigID int,
	@Param1 sql_variant = null output,
	@Param2 sql_variant = null output,
	@Param3 sql_variant = null output,
	@Param4 sql_variant = null output,
	@Param5 sql_variant = null output,
	@Param6 sql_variant = null output,
	@IsInitializationCompleted bit = null output,
	@EvaluateAsDelta bit = 0
)
as
begin
	set nocount, xact_abort on;

	declare	@PublicationID int,
			@SourceDatabaseName sysname, @SourceConnectionString nvarchar(max), @Script nvarchar(max);
	select	@PublicationID = c.PublicationID, @Param1 = c.Param1, @Param2 = c.Param2,
			@SourceDatabaseName = sc.DatabaseName, @SourceConnectionString = sc.ConnectionString, @Script = f.Script,
			@Param3 = g.Param3, @Param4 = g.Param4, @Param5 = g.Param5, @Param6 = g.Param6,
			@IsInitializationCompleted = iif(@EvaluateAsDelta = 1 and g.Param4 is not null, 1, isnull(g.IsInitializationCompleted, 0))
	from z.SyncConfig c
		inner join z.SyncFilter f on f.FilterID = c.FilterID
		inner join z.SyncPublication pub on pub.PublicationID = c.PublicationID
		inner join z.SyncConnection sc on sc.ConnectionID = pub.SourceConnectionID
		left join z.SyncProgress g on g.ConfigID = c.ConfigID
	where c.ConfigID = @ConfigID
		and c.IsActive = 1
		and pub.IsActive = 1
		and sc.IsActive = 1;
	if @@rowcount = 0
		throw 50000, 'An active Sync config, publication, source connection, and filter are required.', 1;
	if @SourceConnectionString is not null
		throw 50000, 'The Sync application must run the filter on the remote source connection.', 1;

	declare	@Procedure nvarchar(300) = quotename(isnull(@SourceDatabaseName, db_name())) + N'.sys.sp_executesql',
			@Parameters nvarchar(max) = N'@ConfigID int, @PublicationID int, @IsInitializationCompleted bit output, @Param1 sql_variant output, @Param2 sql_variant output, @Param3 sql_variant output, @Param4 sql_variant output, @Param5 sql_variant output, @Param6 sql_variant output';
	exec @Procedure @Script, @Parameters,
					@ConfigID = @ConfigID, @PublicationID = @PublicationID,
					@IsInitializationCompleted = @IsInitializationCompleted output,
					@Param1 = @Param1 output, @Param2 = @Param2 output,
					@Param3 = @Param3 output, @Param4 = @Param4 output,
					@Param5 = @Param5 output, @Param6 = @Param6 output;
end
go
