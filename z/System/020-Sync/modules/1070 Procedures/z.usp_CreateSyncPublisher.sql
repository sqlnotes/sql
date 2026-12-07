create or alter procedure z.usp_CreateSyncPublisher
(
	@PublisherName nvarchar(128),
	@PublisherID int = null output,
	@TargetConnectionID int = 1,
	@SourceConnectionID int = 1,
	@MaxInitializationTasks int = 3,
	@MaxIncrementalTasks int = 3,
	@SyncIntervalInSecond int = 30,
	@IsActive bit = 1,
	@Description nvarchar(max) = null,
	@SourceTransactionIsolationLevel varchar(32) = 'read uncommitted'
)
as
begin
	set nocount, xact_abort on;

	select @PublisherID = PublicationID
	from z.SyncPublication
	where Name = @PublisherName;
	if @@rowcount = 0
	begin
		select @PublisherID = next value for z.SeqSyncPublication;
		insert into z.SyncPublication(PublicationID, Name, Description, SourceConnectionID, SourceTransactionIsolationLevel, TargetConnectionID,
									  MaxInitializationTasks, MaxIncrementalTasks, SyncIntervalInSecond, IsActive)
			values(@PublisherID, @PublisherName, @Description, @SourceConnectionID, @SourceTransactionIsolationLevel, @TargetConnectionID,
				   @MaxInitializationTasks, @MaxIncrementalTasks, @SyncIntervalInSecond, @IsActive);
	end
end
go
