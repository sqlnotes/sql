create or alter procedure z.usp_SyncGetKafkaConfigIDsByPublisher(
    @Pub nvarchar(200)=null) as
begin
    set nocount on
    select c.ConfigID
    from z.SyncConfig c
             inner join z.SyncPublication p on p.PublicationID = c.PublicationID
             inner join z.SyncFilter f on f.FilterID = c.SyncFilterID
    where c.IsActive = 1
      and p.IsActive = 1
      and f.Name = N'Kafka'
      and (@Pub is null or p.Name in (select value from string_split(@Pub, ',')))
end


go
