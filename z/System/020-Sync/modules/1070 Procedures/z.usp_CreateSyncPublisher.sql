create or alter procedure z.usp_CreateSyncPublisher
(
	@PublisherName nvarchar(128),
	@PublisherID int = null output,
	@TargetConnectionID int = null,
	@SourceConnectionID int = null,
	@MaxInitializationTasks int = 3,
	@MaxIncrementalTasks int = 3,
	@SyncIntervalInSecond int = 30,
	@IsActive bit = 0,
	@Description nvarchar(max) = null
)
as
begin
	set nocount, xact_abort on;

	select @PublisherID = PublicationID
	from z.SyncPublication
	where Name = @PublisherName;
	if @@rowcount = 0
	begin
		declare @InsertedPublication table (PublicationID int not null);
		insert into z.SyncPublication(Name, Description, SourceConnectionID, TargetConnectionID, MaxInitializationTasks,
									  MaxIncrementalTasks, SyncIntervalInSecond, IsActive)
			output inserted.PublicationID into @InsertedPublication
			values(@PublisherName, @Description, @SourceConnectionID, @TargetConnectionID, @MaxInitializationTasks,
				   @MaxIncrementalTasks, @SyncIntervalInSecond, @IsActive);
		set @PublisherID = (select PublicationID from @InsertedPublication);
	end
end
go
