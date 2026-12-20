/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/modules/1070%20Procedures/z.usp_CreateSyncPublisher.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/docs/reference/z.usp_CreateSyncPublisher.md

Creates or retrieves a z.SyncPublication row.
*/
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
