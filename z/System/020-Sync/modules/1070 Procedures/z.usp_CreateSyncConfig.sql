/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/modules/1070%20Procedures/z.usp_CreateSyncConfig.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/docs/reference/z.usp_CreateSyncConfig.md

Upserts z.SyncConfig, reconciles z.SyncConfigEvent lifecycle scripts, and optionally clears progress.
*/
create or alter procedure z.usp_CreateSyncConfig
(
	@PublicationID int = null output,
	@PublicationName nvarchar(128) = null,
	@Name nvarchar(300),
	@InitializationScript nvarchar(max) = null,
	@FilterID int,
	@FilteredScript nvarchar(max),
	@Param1 sql_variant = null,
	@Param2 sql_variant = null,
	@TargetObject nvarchar(256),
	@BatchSize int = 1500,
	@IsActive bit = 1,
	@ClearProgress int = 0,
	@ConfigID int = null output,
	@Description nvarchar(max) = null,
	@ControllerPreExecutionScript nvarchar(max) = null,
	@ControllerPreBatchScript nvarchar(max) = null,
	@ControllerPostBatchScript nvarchar(max) = null,
	@ControllerPostExecutionScript nvarchar(max) = null,
	@SourcePreExecutionScript nvarchar(max) = null,
	@SourcePreBatchScript nvarchar(max) = null,
	@SourcePostBatchScript nvarchar(max) = null,
	@SourcePostExecutionScript nvarchar(max) = null,
	@TargetPreExecutionScript nvarchar(max) = null,
	@TargetPreBatchScript nvarchar(max) = null,
	@TargetPostBatchScript nvarchar(max) = null,
	@TargetPostExecutionScript nvarchar(max) = null,
	@InitDeltaIntervalInSecond int = 0
)
as
begin
	set nocount, xact_abort on;

	if @PublicationID is null and @PublicationName is null
		throw 50000, 'Either @PublicationID or @PublicationName must be provided.', 1;

	declare	@IsUpdate bit = 0, @ConfigChanged bit = 0;
	begin tran;

	if @PublicationID is null
		exec z.usp_CreateSyncPublisher @PublisherName = @PublicationName, @PublisherID = @PublicationID output;

	update c
		set @IsUpdate = 1,
			@ConfigChanged = iif(exists (select c.InitializationScript except select @InitializationScript)
									or c.FilteredScript <> @FilteredScript or c.FilterID <> @FilterID
									or c.TargetObject <> @TargetObject or c.PublicationID <> @PublicationID
									or exists (select c.Param1 except select @Param1)
									or exists (select c.Param2 except select @Param2), 1, 0),
			@ConfigID = c.ConfigID, PublicationID = @PublicationID, InitializationScript = @InitializationScript,
			FilterID = @FilterID, FilteredScript = @FilteredScript, Param1 = @Param1, Param2 = @Param2,
			TargetObject = @TargetObject, BatchSize = @BatchSize, InitDeltaIntervalInSecond = @InitDeltaIntervalInSecond,
			IsActive = @IsActive, Description = @Description
	from z.SyncConfig c
	where c.Name = @Name;
	if @@rowcount = 0
	begin
		select @ConfigID = next value for z.SeqSyncConfig;
		insert into z.SyncConfig(ConfigID, Name, PublicationID, Description, InitializationScript, FilterID, FilteredScript, Param1, Param2, TargetObject, BatchSize, InitDeltaIntervalInSecond, IsActive)
			values(@ConfigID, @Name, @PublicationID, @Description, @InitializationScript, @FilterID, @FilteredScript, @Param1, @Param2, @TargetObject, @BatchSize, @InitDeltaIntervalInSecond, @IsActive);
	end;

	declare @EventChanges table (ActionName nvarchar(10) not null);
	;with s as
	(
		select ExecutionSide, EventType, Script
		from (values
			('Controller', 'PreExecution', @ControllerPreExecutionScript),
			('Controller', 'PreBatch', @ControllerPreBatchScript),
			('Controller', 'PostBatch', @ControllerPostBatchScript),
			('Controller', 'PostExecution', @ControllerPostExecutionScript),
			('Source', 'PreExecution', @SourcePreExecutionScript),
			('Source', 'PreBatch', @SourcePreBatchScript),
			('Source', 'PostBatch', @SourcePostBatchScript),
			('Source', 'PostExecution', @SourcePostExecutionScript),
			('Target', 'PreExecution', @TargetPreExecutionScript),
			('Target', 'PreBatch', @TargetPreBatchScript),
			('Target', 'PostBatch', @TargetPostBatchScript),
			('Target', 'PostExecution', @TargetPostExecutionScript)
		) v(ExecutionSide, EventType, Script)
		where v.Script is not null
	),
	t as
	(
		select ConfigID, ExecutionSide, EventType, Script
		from z.SyncConfigEvent
		where ConfigID = @ConfigID
	)
	merge t
	using s on t.ExecutionSide = s.ExecutionSide and t.EventType = s.EventType
	when not matched then
		insert (ConfigID, ExecutionSide, EventType, Script)
		values (@ConfigID, s.ExecutionSide, s.EventType, s.Script)
	when matched and t.Script <> s.Script then
		update set t.Script = s.Script
	when not matched by source then
		delete
	output $action into @EventChanges;

	if @IsUpdate = 1 and exists (select 1 from @EventChanges)
		select @ConfigChanged = 1;

	if @ClearProgress = 1 or (@ClearProgress = 2 and @ConfigChanged = 1)
	begin
		delete z.SyncProgress where ConfigID = @ConfigID;
		delete z.SyncHistory where ConfigID = @ConfigID;
	end;

	commit;
end
go
