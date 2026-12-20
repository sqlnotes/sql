/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/030-CopyMoveSwap/modules/1070%20Procedures/z.usp_CopyDatabaseSync.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/030-CopyMoveSwap/docs/copy-database.md#zusp_copydatabasesync

Synchronizes all active prepared tables in a CopyDatabase campaign single-threaded by
delegating to z.usp_SyncOne outside any caller transaction.
*/
create or alter procedure z.usp_CopyDatabaseSync
(
	@PublicationID int = null,
	@PublicationName nvarchar(128) = null,
	@RaiseError bit = 0
)
as
begin
	set nocount, xact_abort on;
	if @@trancount > 0
		throw 50000, 'z.usp_CopyDatabaseSync cannot be executed inside an active transaction.', 1;

	declare	@IsRaiseError bit = isnull(@RaiseError, 0),
			@ResolvedPubID int;

	exec z.usp_CopyDatabaseResolvePublication	@PublicationID = @PublicationID,
												@PublicationName = @PublicationName,
												@ResolvedPubID = @ResolvedPubID output;

	create table #SyncConfigs (ConfigID int not null primary key);
	insert into #SyncConfigs (ConfigID)
		select	c.ConfigID
		from z.SyncConfig c
			inner join z.SyncProgress g on g.ConfigID = c.ConfigID
		where c.PublicationID = @ResolvedPubID
			and c.IsActive = 1
			and try_convert(nvarchar(50), g.Param5) = N'Prepared'
		order by c.ConfigID;

	if not exists (select 1 from #SyncConfigs)
	begin
		print 'No active prepared database-copy configs found to synchronize.';
		return;
	end;

	declare	@CfgID int;
	declare cSync cursor local static forward_only read_only for
		select	ConfigID
		from #SyncConfigs
		order by ConfigID;
	open cSync;
	fetch next from cSync into @CfgID;
	while @@fetch_status = 0
	begin
		exec z.usp_SyncOne @ConfigID = @CfgID, @RaiseError = @IsRaiseError;
		fetch next from cSync into @CfgID;
	end;
	close cSync;
	deallocate cSync;
end
go
