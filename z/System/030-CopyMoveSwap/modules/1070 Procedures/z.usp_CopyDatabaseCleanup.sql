/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/030-CopyMoveSwap/modules/1070%20Procedures/z.usp_CopyDatabaseCleanup.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/030-CopyMoveSwap/docs/copy-database.md#zusp_copydatabasecleanup

Aborts or cleans up an unfinished CopyDatabase campaign by dropping ONLY campaign-owned
temporary v_<Table>_z_Interface views/triggers in the target database and disabling the
campaign's SyncConfig and SyncPublication rows (marking unfinalized configs Cancelled).
Never drops target tables, never deletes Sync metadata history, and never disables Change
Tracking.
*/
create or alter procedure z.usp_CopyDatabaseCleanup
(
	@PublicationID int = null,
	@PublicationName nvarchar(128) = null,
	@ShowPlan tinyint = 0,
	@PlanJson nvarchar(max) = null output
)
as
begin
	set nocount, xact_abort on;
	declare	@PlanMode tinyint = isnull(@ShowPlan, 0);
	if @PlanMode not in (0, 1, 2)
		throw 50000, '@ShowPlan must be 0, 1, or 2.', 1;

	declare	@ResolvedPubID int, @PubDescription nvarchar(max),
			@SourceDatabase sysname, @TargetDatabase sysname;

	exec z.usp_CopyDatabaseResolvePublication	@PublicationID = @PublicationID,
												@PublicationName = @PublicationName,
												@ResolvedPubID = @ResolvedPubID output,
												@PubDescription = @PubDescription output,
												@SourceDatabase = @SourceDatabase output,
												@TargetDatabase = @TargetDatabase output;

	declare	@TargetExec nvarchar(300) = quotename(@TargetDatabase) + N'.sys.sp_executesql';

	create table #CleanupConfigs(
									ConfigID int not null primary key, TargetObject nvarchar(256) not null,
									ConfigActive bit not null, LifecycleState nvarchar(50),
									InterfaceQuoted nvarchar(520), InterfaceExists bit not null default (0)
								);

	insert into #CleanupConfigs (ConfigID, TargetObject, ConfigActive, LifecycleState, InterfaceQuoted)
		select	c.ConfigID,
				c.TargetObject,
				c.IsActive,
				try_convert(nvarchar(50), g.Param5),
				case
					when parsename(c.TargetObject, 1) is not null and parsename(c.TargetObject, 2) is not null
						and parsename(c.TargetObject, 3) is null and parsename(c.TargetObject, 4) is null
					then quotename(parsename(c.TargetObject, 2)) + N'.' + quotename(parsename(c.TargetObject, 1))
				end
		from z.SyncConfig c
			left join z.SyncProgress g on g.ConfigID = c.ConfigID
		where c.PublicationID = @ResolvedPubID;

	exec @TargetExec	N'
update #CleanupConfigs
	set InterfaceExists = iif(
								LifecycleState = N''Prepared''
								and InterfaceQuoted is not null
								and object_id(InterfaceQuoted, N''V'') is not null
								and exists (
												select	1
												from sys.triggers tr
												where tr.parent_id = object_id(InterfaceQuoted, N''V'')
													and tr.is_instead_of_trigger = 1
													and tr.name = N''TRI_'' + object_name(object_id(InterfaceQuoted, N''V''))
											),
								1,
								0
							);';

	if @PlanMode in (1, 2)
	begin
		create table #Plan (Ordinal int identity(1, 1) not null primary key, PartName varchar(40) not null, Definition nvarchar(max) not null);

		insert into #Plan (PartName, Definition)
			select	'Drop Interface', N'drop view if exists ' + InterfaceQuoted + N';'
			from #CleanupConfigs
			where InterfaceExists = 1
			order by ConfigID;

		insert into #Plan (PartName, Definition)
			select	'Disable Config', N'update z.SyncConfig set IsActive = 0 where ConfigID = ' + cast(ConfigID as nvarchar(20)) + N';'
			from #CleanupConfigs
			where ConfigActive = 1
			order by ConfigID;

		insert into #Plan (PartName, Definition)
			select	'Cancel Progress', N'update z.SyncProgress set Param5 = N''Cancelled'' where ConfigID = ' + cast(ConfigID as nvarchar(20)) + N';'
			from #CleanupConfigs
			where LifecycleState = N'Prepared'
			order by ConfigID;

		if exists (select 1 from z.SyncPublication where PublicationID = @ResolvedPubID and IsActive = 1)
			insert into #Plan (PartName, Definition)
				values ('Disable Publication', N'update z.SyncPublication set IsActive = 0 where PublicationID = ' + cast(@ResolvedPubID as nvarchar(20)) + N';');

		select	@PlanJson = isnull((
										select	Ordinal, PartName, Definition
										from #Plan
										order by Ordinal
										for json path
									), N'[]');
		if @PlanMode = 1
			select	Ordinal, PartName, Definition
			from #Plan
			order by Ordinal;
		return;
	end;

	declare	@LockOwner varchar(32) = iif(@@trancount > 0, 'Transaction', 'Session'),
			@CfgID int, @InterfaceQuoted nvarchar(520), @SemName nvarchar(200), @LockSlot int, @DropSql nvarchar(max);

	create table #HeldSemaphores (SemaphoreName nvarchar(200) not null, Slot int not null);

	begin try
		declare cClean cursor local static forward_only read_only for
			select	ConfigID, InterfaceQuoted
			from #CleanupConfigs
			where LifecycleState = N'Prepared' or ConfigActive = 1
			order by ConfigID;
		open cClean;
		fetch next from cClean into @CfgID, @InterfaceQuoted;
		while @@fetch_status = 0
		begin
			select	@SemName = N'z.Sync:' + cast(@CfgID as nvarchar(20)),
					@LockSlot = 0;
			exec @LockSlot = z.usp_AcquireSemaphore @SemaphoreName = @SemName, @TotalCount = 1, @LockOwner = @LockOwner, @LockTimeout = -1;
			if isnull(@LockSlot, 0) < 1
				throw 50000, 'Failed to acquire Sync semaphore for CopyDatabase cleanup.', 1;

			if @LockOwner = 'Session'
				insert into #HeldSemaphores (SemaphoreName, Slot) values (@SemName, @LockSlot);

			if @InterfaceQuoted is not null
				and exists (select 1 from z.SyncProgress where ConfigID = @CfgID and try_convert(nvarchar(50), Param5) = N'Prepared')
			begin
				select	@DropSql = N'
if object_id(@InterfaceQuoted, N''V'') is not null
	and exists (
					select	1
					from sys.triggers tr
					where tr.parent_id = object_id(@InterfaceQuoted, N''V'')
						and tr.is_instead_of_trigger = 1
						and tr.name = N''TRI_'' + object_name(object_id(@InterfaceQuoted, N''V''))
				)
begin
	declare	@Sql nvarchar(max) = N''drop view '' + @InterfaceQuoted + N'';'';
	exec(@Sql);
end;';
				exec @TargetExec @DropSql, N'@InterfaceQuoted nvarchar(520)', @InterfaceQuoted = @InterfaceQuoted;
			end;

			update z.SyncConfig set IsActive = 0 where ConfigID = @CfgID and IsActive <> 0;
			update z.SyncProgress set Param5 = N'Cancelled' where ConfigID = @CfgID and try_convert(nvarchar(50), Param5) = N'Prepared';

			if @LockOwner = 'Session'
			begin
				exec z.usp_ReleaseSemaphore @SemaphoreName = @SemName, @SuppressException = 1, @Slot = @LockSlot, @LockOwner = 'Session';
				delete from #HeldSemaphores where SemaphoreName = @SemName and Slot = @LockSlot;
			end;

			fetch next from cClean into @CfgID, @InterfaceQuoted;
		end;
		close cClean;
		deallocate cClean;

		update z.SyncPublication set IsActive = 0 where PublicationID = @ResolvedPubID and IsActive <> 0;
	end try
	begin catch
		if @LockOwner = 'Session' and exists (select 1 from #HeldSemaphores)
		begin
			declare cRel cursor local static forward_only read_only for select SemaphoreName, Slot from #HeldSemaphores;
			open cRel;
			fetch next from cRel into @SemName, @LockSlot;
			while @@fetch_status = 0
			begin
				exec z.usp_ReleaseSemaphore @SemaphoreName = @SemName, @SuppressException = 1, @Slot = @LockSlot, @LockOwner = 'Session';
				fetch next from cRel into @SemName, @LockSlot;
			end;
			close cRel;
			deallocate cRel;
		end;
		throw;
	end catch;
end
go
