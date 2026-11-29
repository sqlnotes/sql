create or alter procedure z.usp_CreateSyncConfig
(
	@Name varchar(128),
	@InitializationQuery nvarchar(max),
	@SyncFilterID int,
	@FilteredQuery nvarchar(max),
	@SourceTable nvarchar(256),
	@FilterField nvarchar(128),
	@TargetObject nvarchar(256),
	@TargetObjectFieldList nvarchar(max),
	@BatchSize int,
	@IsActive bit,
	@ClearProgress int = 0,
	@ConfigID int = null output,
	@PublicationID int = null,
	@Description nvarchar(max) = null
)
as
begin
	set nocount, xact_abort on;

	update z.SyncConfig
		set @ClearProgress = case
								when @ClearProgress in (0, 1) then @ClearProgress
								when @ClearProgress = 2 and (
									TargetObjectFieldList <> @TargetObjectFieldList or SyncFilterID <> @SyncFilterID
									or TargetObject <> @TargetObject or exists (select PublicationID except select @PublicationID)
								) then 1
								else 0
							end,
			@ConfigID = ConfigID, PublicationID = @PublicationID, InitializationQuery = @InitializationQuery,
			SyncFilterID = @SyncFilterID, FilteredQuery = @FilteredQuery, SourceTable = @SourceTable, FilterField = @FilterField,
			TargetObject = @TargetObject, TargetObjectFieldList = @TargetObjectFieldList, BatchSize = @BatchSize,
			IsActive = @IsActive, Description = @Description
	where Name = @Name;
	if @@rowcount = 0
	begin
		declare @InsertedConfig table (ConfigID int not null);
		insert into z.SyncConfig(Name, PublicationID, InitializationQuery, SyncFilterID, FilteredQuery,
								 SourceTable, FilterField, TargetObject, TargetObjectFieldList, BatchSize, IsActive, Description)
			output inserted.ConfigID into @InsertedConfig
			values(@Name, @PublicationID, @InitializationQuery, @SyncFilterID, @FilteredQuery,
				   @SourceTable, @FilterField, @TargetObject, @TargetObjectFieldList, @BatchSize, @IsActive, @Description);
		set @ConfigID = (select ConfigID from @InsertedConfig);
	end

	if @ClearProgress = 1
	begin
		delete z.SyncProgress where ConfigID = @ConfigID;
		delete z.SyncHistory where ConfigID = @ConfigID;
		delete z.SyncError where ConfigID = @ConfigID;
	end
end
go
