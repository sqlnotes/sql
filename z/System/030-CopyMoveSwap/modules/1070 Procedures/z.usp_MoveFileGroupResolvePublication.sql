/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/030-CopyMoveSwap/modules/1070%20Procedures/z.usp_MoveFileGroupResolvePublication.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/030-CopyMoveSwap/docs/reference/z.usp_MoveFileGroupResolvePublication.md

Internal helper for z.usp_MoveFileGroupSync, z.usp_MoveFileGroupCutover, and
z.usp_MoveFileGroupCleanup that validates and resolves a MoveFileGroup SyncPublication.
*/
create or alter procedure z.usp_MoveFileGroupResolvePublication
(
	@PublicationID int = null,
	@PublicationName nvarchar(128) = null,
	@ResolvedPubID int = null output,
	@PubDescription nvarchar(max) = null output,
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
			@TargetDatabase = isnull(sc.DatabaseName, db_name()),
			@IsRemote = iif(sc.ConnectionString is not null or tc.ConnectionString is not null or pub.SourceConnectionID <> pub.TargetConnectionID, 1, 0)
	from z.SyncPublication pub
		inner join z.SyncConnection sc on sc.ConnectionID = pub.SourceConnectionID
		inner join z.SyncConnection tc on tc.ConnectionID = pub.TargetConnectionID
	where (@PublicationID is not null and pub.PublicationID = @PublicationID)
		or (@PublicationID is null and pub.Name = @CleanPubName);

	if @ResolvedPubID is null
		throw 50000, 'Could not find the MoveFileGroup publication.', 1;
	if @PublicationID is not null and @CleanPubName is not null and @ResolvedPubName <> @CleanPubName
		throw 50000, '@PublicationID and @PublicationName refer to different publications.', 1;
	if @PubDescription is null
		or isjson(@PubDescription) <> 1
		or json_value(@PubDescription, N'$.Kind') <> N'MoveFileGroup'
		throw 50000, 'Target publication is not a MoveFileGroup publication.', 1;
	if @IsRemote = 1
		throw 50000, 'MoveFileGroup supports only local same-instance database connections.', 1;
	if not exists (select 1 from sys.databases where name = @TargetDatabase and state = 0 and has_dbaccess(name) = 1)
		throw 50000, 'Target database must be online and accessible.', 1;
end
go
