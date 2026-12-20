/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/030-CopyMoveSwap/modules/1070%20Procedures/z.usp_MoveFileGroupCutover.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/030-CopyMoveSwap/docs/move-filegroup.md#zusp_movefilegroupcutover

Performs atomic ALL-table lossless cutover for a MoveFileGroup campaign within a
caller-initiated transaction by delegating to z.usp_MoveTableCutover and, when
@DropBackupTable = 1, dropping any cloned source partition schemes that no longer have
referencing indexes.
*/
create or alter procedure z.usp_MoveFileGroupCutover
(
	@PublicationID int = null,
	@PublicationName nvarchar(128) = null,
	@BackupTables nvarchar(max) = null output,
	@DropBackupTable bit = 0,
	@WithCheck bit = 1,
	@FinalSyncIterations int = 3,
	@ShowPlan bit = 0
)
as
begin
	set nocount, xact_abort on;
	declare	@IsShowPlan bit = isnull(@ShowPlan, 0),
			@IsDropBackup bit = isnull(@DropBackupTable, 0),
			@IsWithCheck bit = isnull(@WithCheck, 1);

	if @IsShowPlan = 0 and @@trancount = 0
		throw 50000, 'z.usp_MoveFileGroupCutover must be executed within an active transaction.', 1;
	if @IsShowPlan = 0
		and exists (select 1 from sys.dm_exec_sessions where session_id = @@spid and transaction_isolation_level in (1, 5))
		throw 50000, 'z.usp_MoveFileGroupCutover cannot run under READ UNCOMMITTED or SNAPSHOT isolation; use READ COMMITTED, REPEATABLE READ, or SERIALIZABLE.', 1;

	declare	@ResolvedPubID int, @PubDescription nvarchar(max), @TargetDatabase sysname;
	exec z.usp_MoveFileGroupResolvePublication	@PublicationID = @PublicationID,
												@PublicationName = @PublicationName,
												@ResolvedPubID = @ResolvedPubID output,
												@PubDescription = @PubDescription output,
												@TargetDatabase = @TargetDatabase output;

	create table #CutoverSchemes (OldScheme nvarchar(128) not null, NewScheme nvarchar(128) not null, CanDrop bit not null default (0));
	insert into #CutoverSchemes (OldScheme, NewScheme)
		select	OldScheme, NewScheme
		from openjson(@PubDescription, N'$.PartitionSchemes') with (
			OldScheme nvarchar(128) '$.OldScheme',
			NewScheme nvarchar(128) '$.NewScheme'
		)
		where OldScheme is not null and NewScheme is not null;

	declare	@DatabaseExecutor nvarchar(300) = quotename(@TargetDatabase) + N'.sys.sp_executesql';

	if @IsShowPlan = 1
	begin
		create table #MoveTablePlanSink (Ordinal int identity(1, 1) not null primary key, PartName varchar(40) not null, Definition nvarchar(max) not null);

		exec z.usp_MoveTableCutover	@PublicationID = @ResolvedPubID,
									@BackupTables = @BackupTables output,
									@DropBackupTable = @IsDropBackup,
									@WithCheck = @IsWithCheck,
									@FinalSyncIterations = @FinalSyncIterations,
									@ShowPlan = 1;

		if @IsDropBackup = 1 and exists (select 1 from #CutoverSchemes)
		begin
			create table #CutoverSources (SourceTableName nvarchar(520) not null);
			insert into #CutoverSources (SourceTableName)
				select	try_convert(nvarchar(520), Param1)
				from z.SyncConfig
				where PublicationID = @ResolvedPubID
					and IsActive = 1
					and Param1 is not null;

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
																	from #CutoverSources cs
																	where object_id(cs.SourceTableName, N''U'') = i.object_id
																)
										),
						1, 0
					)
from #CutoverSchemes s
	left join sys.partition_schemes ps on ps.name collate Latin1_General_100_BIN2 = s.OldScheme collate Latin1_General_100_BIN2;';

			insert into #MoveTablePlanSink (PartName, Definition)
				select	'Drop Partition Scheme',
						N'drop partition scheme ' + quotename(OldScheme) + N';'
				from #CutoverSchemes
				where CanDrop = 1
				order by OldScheme;
		end;

		select	Ordinal, PartName, Definition
		from #MoveTablePlanSink
		order by Ordinal;
		return;
	end;

	begin try
		save tran z_usp_MoveFileGroupCutover;

		exec z.usp_MoveTableCutover	@PublicationID = @ResolvedPubID,
									@BackupTables = @BackupTables output,
									@DropBackupTable = @IsDropBackup,
									@WithCheck = @IsWithCheck,
									@FinalSyncIterations = @FinalSyncIterations,
									@ShowPlan = 0;

		if @IsDropBackup = 1 and exists (select 1 from #CutoverSchemes)
		begin
			exec @DatabaseExecutor	N'
update s
	set CanDrop = iif(
						ps.data_space_id is not null
						and not exists (select 1 from sys.indexes i where i.data_space_id = ps.data_space_id),
						1, 0
					)
from #CutoverSchemes s
	left join sys.partition_schemes ps on ps.name collate Latin1_General_100_BIN2 = s.OldScheme collate Latin1_General_100_BIN2;';

			declare	@DropSchemesSQL nvarchar(max);
			select	@DropSchemesSQL = string_agg(cast(N'drop partition scheme ' + quotename(OldScheme) + N';' as nvarchar(max)), N' ') within group (order by OldScheme)
			from #CutoverSchemes
			where CanDrop = 1;

			if @DropSchemesSQL is not null
				exec @DatabaseExecutor @DropSchemesSQL;
		end;
	end try
	begin catch
		if xact_state() = 1
			rollback tran z_usp_MoveFileGroupCutover;
		throw;
	end catch;
end
go
