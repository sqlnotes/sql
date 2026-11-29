create or alter procedure z.usp_SyncGetAllConfigIDsByPublisher
(
	@PublisherNames nvarchar(max) = null
) as
begin
	set nocount on
	declare @Names table(Name nvarchar(128) primary key with(ignore_dup_key = on))

	select @PublisherNames = nullif(rtrim(@PublisherNames), '')

	if @PublisherNames is not null
	begin
		insert into @Names(Name)
			select nullif(trim(value), '')
			from string_split(@PublisherNames, ',')
			where nullif(trim(value), '') is not null
	end

	select p.PublicationID, p.MaxInitializationTasks, p.MaxIncrementalTasks, p.SyncIntervalInSecond
	from z.SyncPublication p
	where p.IsActive = 1
		and (@PublisherNames is null or p.Name in (select Name from @Names))

	select	c.ConfigID,
			g.NeedInitialization ShouldInitialize,
			p.PublicationID
	from z.SyncConfig c
		inner join z.SyncPublication p on p.PublicationID = c.PublicationID
		inner join z.SyncFilter f on f.FilterID = c.SyncFilterID
		inner join z.v_SyncProgress g on g.ConfigID = c.ConfigID
	where c.IsActive = 1
		and p.IsActive = 1
		and f.Name <> N'Kafka'
		and (@PublisherNames is null or p.Name in (select Name from @Names))
		and applock_test('public', cast(c.ConfigID as nvarchar(20)) + '-z.usp_SyncGetLock', 'Exclusive', 'Session') = 1
		and applock_mode('public', cast(c.ConfigID as nvarchar(20)) + '-z.usp_SyncGetLock', 'Session') = 'NoLock'
end


go
