/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/030-CopyMoveSwap/modules/1070%20Procedures/z.usp_MoveFileGroupCleanup.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/030-CopyMoveSwap/docs/move-filegroup.md#zusp_movefilegroupcleanup

Cleans up a MoveFileGroup campaign within a caller-initiated transaction by delegating to
z.usp_MoveTableCleanup and dropping unused cloned partition schemes (NewScheme on cancel,
or OldScheme on post-swap @DropBackupTable = 1 when no referencing indexes remain).
*/
create or alter procedure z.usp_MoveFileGroupCleanup
(
	@PublicationID int = null,
	@PublicationName nvarchar(128) = null,
	@DropBackupTable bit = 0,
	@ShowPlan bit = 0
)
as
begin
	set nocount, xact_abort on;
	declare	@IsShowPlan bit = isnull(@ShowPlan, 0),
			@IsDropBackup bit = isnull(@DropBackupTable, 0);

	if @IsShowPlan = 0 and @@trancount = 0
		throw 50000, 'z.usp_MoveFileGroupCleanup must be executed within an active transaction.', 1;

	declare	@ResolvedPubID int, @PubDescription nvarchar(max), @TargetDatabase sysname;
	exec z.usp_MoveFileGroupResolvePublication	@PublicationID = @PublicationID,
												@PublicationName = @PublicationName,
												@ResolvedPubID = @ResolvedPubID output,
												@PubDescription = @PubDescription output,
												@TargetDatabase = @TargetDatabase output;

	declare	@HasSwappedConfigs bit = iif(exists (
													select	1
													from z.SyncConfig c
														inner join z.SyncProgress g on g.ConfigID = c.ConfigID
													where c.PublicationID = @ResolvedPubID
														and try_convert(nvarchar(50), g.Param5) = N'Swapped'
												), 1, 0);

	create table #CleanupSchemes (SchemeName nvarchar(128) not null, CanDrop bit not null default (0));

	insert into #CleanupSchemes (SchemeName)
		select distinct NewScheme
		from openjson(@PubDescription, N'$.PartitionSchemes') with (
			NewScheme nvarchar(128) '$.NewScheme'
		)
		where NewScheme is not null;

	if @HasSwappedConfigs = 1 and @IsDropBackup = 1
		insert into #CleanupSchemes (SchemeName)
			select distinct s.OldScheme
			from openjson(@PubDescription, N'$.PartitionSchemes') with (
				OldScheme nvarchar(128) '$.OldScheme'
			) s
			where s.OldScheme is not null
				and not exists (select 1 from #CleanupSchemes c where c.SchemeName collate Latin1_General_100_BIN2 = s.OldScheme collate Latin1_General_100_BIN2);

	declare	@DatabaseExecutor nvarchar(300) = quotename(@TargetDatabase) + N'.sys.sp_executesql';

	if @IsShowPlan = 1
	begin
		create table #MoveTablePlanSink (Ordinal int identity(1, 1) not null primary key, PartName varchar(40) not null, Definition nvarchar(max) not null);

		exec z.usp_MoveTableCleanup	@PublicationID = @ResolvedPubID,
									@DropBackupTable = @IsDropBackup,
									@ShowPlan = 1;

		if exists (select 1 from #CleanupSchemes)
		begin
			create table #DroppedTables (TableName nvarchar(520) not null);
			insert into #DroppedTables (TableName)
				select	try_convert(nvarchar(520), c.Param2)
				from z.SyncConfig c
					left join z.SyncProgress g on g.ConfigID = c.ConfigID
				where c.PublicationID = @ResolvedPubID
					and try_convert(nvarchar(50), g.Param5) = N'Prepared'
					and nullif(trim(try_convert(nvarchar(520), c.Param2)), N'') is not null
				union all
				select	quotename(parsename(try_convert(nvarchar(520), c.Param1), 2)) + N'.' + quotename(try_convert(nvarchar(520), g.Param6))
				from z.SyncConfig c
					inner join z.SyncProgress g on g.ConfigID = c.ConfigID
				where @IsDropBackup = 1
					and c.PublicationID = @ResolvedPubID
					and try_convert(nvarchar(50), g.Param5) = N'Swapped'
					and nullif(trim(try_convert(nvarchar(520), g.Param6)), N'') is not null
					and parsename(try_convert(nvarchar(520), c.Param1), 2) is not null;

			exec @DatabaseExecutor	N'
update s
	set CanDrop = iif(
						ps.data_space_id is not null
						and not exists (
											select	1
											from sys.indexes i
											where i.data_space_id = ps.data_space_id
												and not exists (
																	select	1
																	from #DroppedTables dt
																	where object_id(dt.TableName, N''U'') = i.object_id
																)
										),
						1, 0
					)
from #CleanupSchemes s
	left join sys.partition_schemes ps on ps.name collate Latin1_General_100_BIN2 = s.SchemeName collate Latin1_General_100_BIN2;';

			insert into #MoveTablePlanSink (PartName, Definition)
				select	'Drop Partition Scheme',
						N'drop partition scheme ' + quotename(SchemeName) + N';'
				from #CleanupSchemes
				where CanDrop = 1
				order by SchemeName;
		end;

		select	Ordinal, PartName, Definition
		from #MoveTablePlanSink
		order by Ordinal;
		return;
	end;

	begin try
		save tran z_usp_MoveFileGroupCleanup;

		exec z.usp_MoveTableCleanup	@PublicationID = @ResolvedPubID,
									@DropBackupTable = @IsDropBackup,
									@ShowPlan = 0;

		if exists (select 1 from #CleanupSchemes)
		begin
			exec @DatabaseExecutor	N'
update s
	set CanDrop = iif(
						ps.data_space_id is not null
						and not exists (select 1 from sys.indexes i where i.data_space_id = ps.data_space_id),
						1, 0
					)
from #CleanupSchemes s
	left join sys.partition_schemes ps on ps.name collate Latin1_General_100_BIN2 = s.SchemeName collate Latin1_General_100_BIN2;';

			declare	@DropSchemesSQL nvarchar(max);
			select	@DropSchemesSQL = string_agg(cast(N'drop partition scheme ' + quotename(SchemeName) + N';' as nvarchar(max)), N' ') within group (order by SchemeName)
			from #CleanupSchemes
			where CanDrop = 1;

			if @DropSchemesSQL is not null
				exec @DatabaseExecutor @DropSchemesSQL;
		end;
	end try
	begin catch
		if xact_state() = 1
			rollback tran z_usp_MoveFileGroupCleanup;
		throw;
	end catch;
end
go
