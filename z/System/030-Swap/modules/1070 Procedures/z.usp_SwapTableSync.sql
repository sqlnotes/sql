/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/030-Swap/modules/1070%20Procedures/z.usp_SwapTableSync.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/030-Swap/docs/readme.md#zusp_swaptablesync

Synchronizes prepared swap configs sequentially using z.usp_SyncOne outside any caller
transaction, skipping busy configs via Sync's non-blocking semaphore and continuing or
raising errors according to @RaiseError.
*/
create or alter procedure z.usp_SwapTableSync
(
	@PublicationID int = null,
	@PublicationName nvarchar(128) = null,
	@TableName nvarchar(max) = null,
	@ConfigID int = null,
	@RaiseError bit = 0
)
as
begin
	set nocount, xact_abort on;
	if @@trancount > 0
		throw 50000, 'z.usp_SwapTableSync cannot be executed inside an active transaction.', 1;

	declare	@CleanPubName nvarchar(128) = nullif(trim(@PublicationName), N''),
			@CleanTableName nvarchar(max) = nullif(trim(@TableName), N''),
			@IsRaiseError bit = isnull(@RaiseError, 0);

	if @PublicationID is null and @CleanPubName is null and @CleanTableName is null and @ConfigID is null
		throw 50000, 'Specify @PublicationID, @PublicationName, @ConfigID, or @TableName.', 1;

	declare	@FilterSchema sysname, @FilterTable sysname;
	if @CleanTableName is not null
	begin
		if parsename(@CleanTableName, 3) is not null
			or parsename(@CleanTableName, 4) is not null
			or parsename(@CleanTableName, 1) is null
			throw 50000, '@TableName must be a valid one- or two-part table name.', 1;
		select	@FilterSchema = parsename(@CleanTableName, 2),
				@FilterTable = parsename(@CleanTableName, 1);
	end;

	create table #SwapSyncCandidates(
										ConfigID int not null primary key, PublicationID int not null, TargetDatabase sysname not null,
										SourceParam1 nvarchar(520) not null, IsolationLevel varchar(32) not null, IsRemote bit not null,
										IsActive bit not null, LifecycleState nvarchar(50), FilterName nvarchar(128) not null,
										MatchesTable bit not null default (0)
									);

	if @ConfigID is not null
	begin
		insert into #SwapSyncCandidates(
											ConfigID, PublicationID, TargetDatabase, SourceParam1, IsolationLevel,
											IsRemote, IsActive, LifecycleState, FilterName
										)
			select	c.ConfigID, c.PublicationID, isnull(sc.DatabaseName, db_name()),
					isnull(try_convert(nvarchar(520), c.Param1), N''), pub.SourceTransactionIsolationLevel,
					iif(sc.ConnectionString is not null or tc.ConnectionString is not null or pub.SourceConnectionID <> pub.TargetConnectionID, 1, 0),
					c.IsActive & pub.IsActive & sc.IsActive & tc.IsActive,
					try_convert(nvarchar(50), g.Param5),
					f.Name
			from z.SyncConfig c
				inner join z.SyncFilter f on f.FilterID = c.FilterID
				inner join z.SyncPublication pub on pub.PublicationID = c.PublicationID
				inner join z.SyncConnection sc on sc.ConnectionID = pub.SourceConnectionID
				inner join z.SyncConnection tc on tc.ConnectionID = pub.TargetConnectionID
				left join z.SyncProgress g on g.ConfigID = c.ConfigID
			where c.ConfigID = @ConfigID;

		if not exists (select 1 from #SwapSyncCandidates)
			throw 50000, 'Could not find the Sync config.', 1;
		if exists (select 1 from #SwapSyncCandidates where FilterName <> N'ChangeTracking' or isnull(LifecycleState, N'') not in (N'Prepared', N'Swapped', N'Cancelled'))
			throw 50000, 'Swap sync supports only ChangeTracking swap configs.', 1;
		if @PublicationID is not null and exists (select 1 from #SwapSyncCandidates where PublicationID <> @PublicationID)
			throw 50000, '@ConfigID does not belong to @PublicationID.', 1;
		if @CleanPubName is not null and not exists (select 1 from z.SyncPublication where PublicationID = (select PublicationID from #SwapSyncCandidates) and Name = @CleanPubName)
			throw 50000, '@ConfigID does not belong to @PublicationName.', 1;
	end
	else if @PublicationID is not null or @CleanPubName is not null
	begin
		declare	@ResolvedPubID int, @ResolvedPubName nvarchar(128);
		select	@ResolvedPubID = PublicationID,
				@ResolvedPubName = Name
		from z.SyncPublication
		where (@PublicationID is not null and PublicationID = @PublicationID)
			or (@PublicationID is null and Name = @CleanPubName);

		if @ResolvedPubID is null
			throw 50000, 'Could not find the Sync publication.', 1;
		if @PublicationID is not null and @CleanPubName is not null and @ResolvedPubName <> @CleanPubName
			throw 50000, '@PublicationID and @PublicationName refer to different publications.', 1;

		insert into #SwapSyncCandidates(
											ConfigID, PublicationID, TargetDatabase, SourceParam1, IsolationLevel,
											IsRemote, IsActive, LifecycleState, FilterName
										)
			select	c.ConfigID, c.PublicationID, isnull(sc.DatabaseName, db_name()),
					isnull(try_convert(nvarchar(520), c.Param1), N''), pub.SourceTransactionIsolationLevel,
					iif(sc.ConnectionString is not null or tc.ConnectionString is not null or pub.SourceConnectionID <> pub.TargetConnectionID, 1, 0),
					c.IsActive & pub.IsActive & sc.IsActive & tc.IsActive,
					try_convert(nvarchar(50), g.Param5),
					f.Name
			from z.SyncConfig c
				inner join z.SyncFilter f on f.FilterID = c.FilterID
				inner join z.SyncPublication pub on pub.PublicationID = c.PublicationID
				inner join z.SyncConnection sc on sc.ConnectionID = pub.SourceConnectionID
				inner join z.SyncConnection tc on tc.ConnectionID = pub.TargetConnectionID
				left join z.SyncProgress g on g.ConfigID = c.ConfigID
			where c.PublicationID = @ResolvedPubID;

		if exists (select 1 from #SwapSyncCandidates where FilterName <> N'ChangeTracking' or isnull(LifecycleState, N'') not in (N'Prepared', N'Swapped', N'Cancelled'))
			throw 50000, 'Swap sync supports only ChangeTracking swap configs.', 1;
	end
	else
	begin
		insert into #SwapSyncCandidates(
											ConfigID, PublicationID, TargetDatabase, SourceParam1, IsolationLevel,
											IsRemote, IsActive, LifecycleState, FilterName
										)
			select	c.ConfigID, c.PublicationID, isnull(sc.DatabaseName, db_name()),
					isnull(try_convert(nvarchar(520), c.Param1), N''), pub.SourceTransactionIsolationLevel,
					iif(sc.ConnectionString is not null or tc.ConnectionString is not null or pub.SourceConnectionID <> pub.TargetConnectionID, 1, 0),
					c.IsActive & pub.IsActive & sc.IsActive & tc.IsActive,
					try_convert(nvarchar(50), g.Param5),
					f.Name
			from z.SyncConfig c
				inner join z.SyncFilter f on f.FilterID = c.FilterID
				inner join z.SyncPublication pub on pub.PublicationID = c.PublicationID
				inner join z.SyncConnection sc on sc.ConnectionID = pub.SourceConnectionID
				inner join z.SyncConnection tc on tc.ConnectionID = pub.TargetConnectionID
				left join z.SyncProgress g on g.ConfigID = c.ConfigID
			where f.Name = N'ChangeTracking'
				and try_convert(nvarchar(50), g.Param5) in (N'Prepared', N'Swapped', N'Cancelled')
				and parsename(try_convert(nvarchar(520), c.Param1), 1) = @FilterTable;
	end;

	if @CleanTableName is not null
	begin
		declare	@CheckDb sysname, @CheckProc nvarchar(300), @ResolvedTableQuoted nvarchar(520);
		declare cResolveTable cursor local static forward_only read_only for
			select distinct TargetDatabase
			from #SwapSyncCandidates
			where IsRemote = 0;
		open cResolveTable;
		fetch next from cResolveTable into @CheckDb;
		while @@fetch_status = 0
		begin
			if exists (select 1 from sys.databases where name = @CheckDb and state = 0 and has_dbaccess(name) = 1)
			begin
				select	@CheckProc = quotename(@CheckDb) + N'.sys.sp_executesql',
						@ResolvedTableQuoted = null;
				exec @CheckProc	N'
select	@ResolvedTableQuoted = quotename(schema_name(schema_id)) + N''.'' + quotename(name)
from sys.tables
where object_id = object_id(@CleanTableName, N''U'');',
								N'@CleanTableName nvarchar(max), @ResolvedTableQuoted nvarchar(520) output',
								@CleanTableName = @CleanTableName,
								@ResolvedTableQuoted = @ResolvedTableQuoted output;

				if @ResolvedTableQuoted is not null
					update #SwapSyncCandidates
						set MatchesTable = 1
					where TargetDatabase = @CheckDb
						and SourceParam1 collate Latin1_General_100_BIN2 = @ResolvedTableQuoted collate Latin1_General_100_BIN2;
			end;
			fetch next from cResolveTable into @CheckDb;
		end;
		close cResolveTable;
		deallocate cResolveTable;

		delete from #SwapSyncCandidates where MatchesTable = 0;

		if not exists (select 1 from #SwapSyncCandidates)
			throw 50000, 'Could not find a swap config matching @TableName.', 1;
	end;

	if @ConfigID is null and @PublicationID is null and @CleanPubName is null
		and (select count(*) from #SwapSyncCandidates where IsActive = 1 and LifecycleState = N'Prepared') > 1
		throw 50000, 'Multiple active swap configs match @TableName; specify @PublicationID, @PublicationName, or @ConfigID.', 1;

	delete from #SwapSyncCandidates
	where IsActive = 0
		or isnull(LifecycleState, N'') <> N'Prepared';

	if not exists (select 1 from #SwapSyncCandidates)
	begin
		print 'No active prepared swap configs found to synchronize.';
		return;
	end;

	if exists (select 1 from #SwapSyncCandidates where IsRemote = 1)
		throw 50000, 'Swap sync supports only local same-instance database connections.', 1;
	if exists (select 1 from #SwapSyncCandidates where FilterName <> N'ChangeTracking')
		throw 50000, 'Swap sync configs must use the ChangeTracking filter.', 1;
	if exists (select 1 from #SwapSyncCandidates where IsolationLevel collate Latin1_General_100_CI_AS = 'read uncommitted')
		throw 50000, 'Swap publication SourceTransactionIsolationLevel cannot be read uncommitted.', 1;

	declare	@TargetConfigID int;
	declare cSyncConfigs cursor local static forward_only read_only for
		select	ConfigID
		from #SwapSyncCandidates
		order by ConfigID;
	open cSyncConfigs;
	fetch next from cSyncConfigs into @TargetConfigID;
	while @@fetch_status = 0
	begin
		exec z.usp_SyncOne @ConfigID = @TargetConfigID, @RaiseError = @IsRaiseError;
		fetch next from cSyncConfigs into @TargetConfigID;
	end;
	close cSyncConfigs;
	deallocate cSyncConfigs;
end
go
