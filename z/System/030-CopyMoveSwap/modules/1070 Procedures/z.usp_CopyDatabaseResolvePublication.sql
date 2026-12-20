/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/030-CopyMoveSwap/modules/1070%20Procedures/z.usp_CopyDatabaseResolvePublication.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/030-CopyMoveSwap/docs/reference/z.usp_CopyDatabaseResolvePublication.md

Internal helper for z.usp_CopyDatabaseSync, z.usp_CopyDatabaseFinalize, and
z.usp_CopyDatabaseCleanup that validates and resolves a CopyDatabase SyncPublication.
*/
create or alter procedure z.usp_CopyDatabaseResolvePublication
(
	@PublicationID int = null,
	@PublicationName nvarchar(128) = null,
	@ResolvedPubID int = null output,
	@PubDescription nvarchar(max) = null output,
	@SourceDatabase sysname = null output,
	@TargetDatabase sysname = null output
)
as
begin
	set nocount, xact_abort on;

	declare	@CleanPubName nvarchar(128) = nullif(trim(@PublicationName), N'');
	if @PublicationID is null and @CleanPubName is null
		throw 50000, 'Specify @PublicationID or @PublicationName.', 1;

	declare	@ResolvedPubName nvarchar(128), @IsRemote bit;
	select	@ResolvedPubID = pub.PublicationID,
			@ResolvedPubName = pub.Name,
			@PubDescription = pub.Description,
			@SourceDatabase = isnull(sc.DatabaseName, db_name()),
			@TargetDatabase = isnull(tc.DatabaseName, db_name()),
			@IsRemote = iif(sc.ConnectionString is not null or tc.ConnectionString is not null, 1, 0)
	from z.SyncPublication pub
		inner join z.SyncConnection sc on sc.ConnectionID = pub.SourceConnectionID
		inner join z.SyncConnection tc on tc.ConnectionID = pub.TargetConnectionID
	where (@PublicationID is not null and pub.PublicationID = @PublicationID)
		or (@PublicationID is null and pub.Name = @CleanPubName);

	if @ResolvedPubID is null
		throw 50000, 'Could not find the CopyDatabase publication.', 1;
	if @PublicationID is not null and @CleanPubName is not null and @ResolvedPubName <> @CleanPubName
		throw 50000, '@PublicationID and @PublicationName refer to different publications.', 1;
	if @PubDescription is null
		or isjson(@PubDescription) <> 1
		or json_value(@PubDescription, N'$.Kind') <> N'CopyDatabase'
		throw 50000, 'Target publication is not a CopyDatabase publication.', 1;
	if @IsRemote = 1
		throw 50000, 'CopyDatabase supports only local same-instance database connections.', 1;
	if db_id(@SourceDatabase) is null or db_id(@TargetDatabase) is null or db_id(@SourceDatabase) = db_id(@TargetDatabase)
		throw 50000, 'CopyDatabase source and target must be distinct existing databases on the local instance.', 1;
	if not exists (select 1 from sys.databases where name = @SourceDatabase and state = 0 and has_dbaccess(name) = 1)
		throw 50000, 'Source database must be online and accessible.', 1;
	if not exists (select 1 from sys.databases where name = @TargetDatabase and state = 0 and has_dbaccess(name) = 1)
		throw 50000, 'Target database must be online and accessible.', 1;
end
go
