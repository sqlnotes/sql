/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/modules/1070%20Procedures/z.usp_SyncDeployTarget.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/docs/reference/z.usp_SyncDeployTarget.md

Executes stored z.SyncSubscriptionInitializationScript rows on the Sync target database.
*/
create or alter procedure z.usp_SyncDeployTarget
(
	@ConfigID int = null,
	@ConfigName nvarchar(300) = null,
	@PublicationID int = null
)
as
begin
	set nocount, xact_abort on;
	set transaction isolation level read committed;
	set cursor_close_on_commit off;

	if @ConfigID is null and nullif(trim(@ConfigName), N'') is null and @PublicationID is null
		throw 50000, 'Either @ConfigID, @ConfigName, or @PublicationID must be provided.', 1;

	declare	@TargetDatabaseName sysname, @Script nvarchar(max), @IsRemote bit;

	if @ConfigID is not null or nullif(trim(@ConfigName), N'') is not null
	begin
		select	@ConfigID = c.ConfigID,
				@PublicationID = c.PublicationID,
				@TargetDatabaseName = tc.DatabaseName,
				@IsRemote = iif(tc.ConnectionString is not null, 1, 0)
		from z.SyncConfig c
			inner join z.SyncPublication pub on pub.PublicationID = c.PublicationID
			inner join z.SyncConnection tc on tc.ConnectionID = pub.TargetConnectionID
		where ((@ConfigID is not null and c.ConfigID = @ConfigID) or (@ConfigID is null and c.Name = @ConfigName));
		if @@rowcount = 0
			throw 50000, 'Could not find the Sync config.', 1;
		if @IsRemote = 1
			throw 50000, 'Target deployment supports only local same-instance target databases.', 1;

		declare cInitScripts cursor local static read_only forward_only for
			select Script
			from z.SyncSubscriptionInitializationScript
			where PublicationID = @PublicationID
				and ConfigID = @ConfigID
			order by ScriptOrder;
		open cInitScripts;
		fetch next from cInitScripts into @Script;
		while @@fetch_status = 0
		begin
			exec z.usp_SyncExecuteSQL @DatabaseName = @TargetDatabaseName, @Query = @Script;
			fetch next from cInitScripts into @Script;
		end;
		close cInitScripts;
		deallocate cInitScripts;
	end
	else
	begin
		select	@TargetDatabaseName = tc.DatabaseName,
				@IsRemote = iif(tc.ConnectionString is not null, 1, 0)
		from z.SyncPublication pub
			inner join z.SyncConnection tc on tc.ConnectionID = pub.TargetConnectionID
		where pub.PublicationID = @PublicationID;
		if @@rowcount = 0
			throw 50000, 'Could not find the Sync publication.', 1;
		if @IsRemote = 1
			throw 50000, 'Target deployment supports only local same-instance target databases.', 1;

		declare cPubScripts cursor local static read_only forward_only for
			select s.Script
			from z.SyncConfig c
				inner join z.SyncSubscriptionInitializationScript s on s.PublicationID = c.PublicationID and s.ConfigID = c.ConfigID
			where c.PublicationID = @PublicationID
				and c.IsActive = 1
			order by c.ConfigID, s.ScriptOrder;
		open cPubScripts;
		fetch next from cPubScripts into @Script;
		while @@fetch_status = 0
		begin
			exec z.usp_SyncExecuteSQL @DatabaseName = @TargetDatabaseName, @Query = @Script;
			fetch next from cPubScripts into @Script;
		end;
		close cPubScripts;
		deallocate cPubScripts;
	end;
end
go
