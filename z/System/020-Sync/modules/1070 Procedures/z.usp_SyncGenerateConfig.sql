create or alter procedure z.usp_SyncGenerateConfig
(
	@PublisherID int = null,
	@FullTableName nvarchar(128),
	@ConfigID int = null output,
	@NeedInitialize bit = 0 output,
	@UpdateAndInitializeWhenNeeded bit = 1,
	@Activate bit = 1,
	@SyncMethod varchar(100) = 'RowVersion'
)
as
begin
	set nocount on
	declare @TableName nvarchar(128) = object_name(object_id(@FullTableName)),
			@SchemaName nvarchar(128) = object_schema_name(object_id(@FullTableName)),
			@InterfaceName nvarchar(128) = quotename(object_schema_name(object_id(@FullTableName))) + '.' + quotename(object_name(object_id(@FullTableName)) + '_Interface'),
			@ConfigName varchar(128) = z.fn_SyncGetConfigName(@PublisherID, @FullTableName),
			@ColumnList nvarchar(max), @ColumnListChangeTracking nvarchar(max), @SyncFilterID int, @FilterField nvarchar(128) = 'RowVersion',
			@InitialQuery nvarchar(max), @FilteredQuery nvarchar(max), @BatchSize int = 1500, @TargetObjectFieldList nvarchar(max),
			@ColumnListChangeDataCapture nvarchar(max)

	select @FullTableName = quotename(@SchemaName) + '.' + quotename(@TableName), @ConfigID = null;
	if @SyncMethod is null or @SyncMethod not in ('ChangeTracking', 'ChangeDataCapture', 'RowVersion', 'Snapshot')
		throw 50000, 'SyncMethod must be ChangeTracking, ChangeDataCapture, RowVersion, or Snapshot.', 1;
	select @SyncFilterID = FilterID from z.SyncFilter where Name = @SyncMethod;
	if @SyncFilterID is null
		throw 50000, 'Run the Sync filter data initializer before generating a config.', 1;
	if @SyncMethod = 'ChangeTracking'
	begin
		if @@trancount = 0
			exec z.usp_SyncEnableChangeTrackingOnDB
		exec z.usp_SyncEnableChangeTracking null, null, @FullTableName
	end
	else if @SyncMethod = 'ChangeDataCapture'
	begin
		exec z.usp_SyncEnableChangeDataCaptureOnDB
		exec z.usp_SyncEnableChangeDataCapture null, null, @FullTableName
	end

	create table #TargetDefinition(ObjectID int null,SchemaName nvarchar(128) null,ObjectName nvarchar(128) null,ColumnName nvarchar(128) null,ColumnID int null,PrimaryKeyOrder int null,DataLength smallint not null,DataType nvarchar(171) null,IsNullable bit null,ReadOnly bit null,CollationName sysname null,IsIdentity bit null,IsComputed bit null,ComputedColumnDefinition nvarchar(max) null,IsTimestamp bit null,SystemType nvarchar(128) null,UserType nvarchar(128) null,MaxLength smallint not null,DataTypeByUserType nvarchar(171) null)
	insert into #TargetDefinition
		exec z.usp_SyncGetTableSchema null, null, @FullTableName
	delete #TargetDefinition where IsComputed = 1 or IsTimestamp = 1

	select @ColumnList = (
							select
									case when (DataType like 'datetime%' or DataType like 'time%') then
										'convert(varchar(100), a0.' + quotename(ColumnName) + ', 121) as '+quotename(ColumnName)
									else
										quotename(ColumnName)
									end + ','

							from #TargetDefinition
							order by ColumnID
							for xml path(''), type
							).value('.', 'nvarchar(max)') + 'cast(0 as bit) ___IsDeleted___'

	select @ColumnListChangeTracking = (
							select
									case when (DataType like 'datetime%' or DataType like 'time%') then
										'convert(varchar(100), ' + iif(PrimaryKeyOrder > 0, 'isnull(a0.' + quotename(ColumnName) + ', ct.' + quotename(ColumnName) + ')', 'a0.' + quotename(ColumnName)) + ', 121) as '+quotename(ColumnName)
									else
										iif(PrimaryKeyOrder > 0, 'isnull(a0.' + quotename(ColumnName) + ', ct.' + quotename(ColumnName)+') as '+quotename(ColumnName) , 'a0.' + quotename(ColumnName))
									end + ','

							from #TargetDefinition
							order by ColumnID
							for xml path(''), type
							).value('.', 'nvarchar(max)') + 'cast(case when ct.sys_change_operation = ''D'' or a0.' + (select top 1 quotename(ColumnName) from #TargetDefinition where PrimaryKeyOrder > 0 order by ColumnID) + ' is null then 1 else 0 end as bit) ___IsDeleted___'

	select @ColumnListChangeDataCapture = (
							select
									case when (DataType like 'datetime%' or DataType like 'time%') then
										'convert(varchar(100), a0.' + quotename(ColumnName) + ', 121) as '+quotename(ColumnName)
									else
										'a0.' + quotename(ColumnName)
									end + ','

							from #TargetDefinition
							order by ColumnID
							for xml path(''), type
							).value('.', 'nvarchar(max)') + 'cast(case when a0.__$operation = 1 then 1 else 0 end as bit) ___IsDeleted___'

	select @TargetObjectFieldList = (
							select quotename(ColumnName) + ','
							from #TargetDefinition
							order by ColumnID
							for xml path(''), type
							).value('.', 'nvarchar(max)') + ' ___IsDeleted___'

		if @SyncMethod = 'RowVersion'
		begin
			select	@InitialQuery = cast('select ' as nvarchar(max)) + @ColumnList + ' from ' + @FullTableName + ' a0'
			select	@FilteredQuery = cast('select ' as nvarchar(max)) + @ColumnList + ' from ' + @FullTableName + ' a0 with(forceseek) where RowVersion > cast(@FromValue as binary(8))	and RowVersion <= cast(@ToValue as binary(8))'
		end
		else if @SyncMethod = 'ChangeTracking'
		begin
			select	@InitialQuery = cast('select ' as nvarchar(max)) + @ColumnList + ' from ' + @FullTableName + ' a0'
			select	@FilteredQuery = cast('declare @From bigint = cast(@FromValue as bigint);select ' as nvarchar(max)) + @ColumnListChangeTracking + '
from changetable(changes ' + @FullTableName + ', @From) ct
	left outer join ' + @FullTableName + ' a0 on ' + stuff((select ' and a0.' + quotename(ColumnName) + ' = ct.' + quotename(ColumnName) from #TargetDefinition where PrimaryKeyOrder > 0 order by ColumnID for xml path(''), type). value('.', 'nvarchar(max)'), 1, 5, '') + '
order by ___IsDeleted___ desc'
		end
		else if @SyncMethod = 'ChangeDataCapture'
		begin
			select	@InitialQuery = cast('select ' as nvarchar(max)) + @ColumnList + ' from ' + @FullTableName + ' a0'
			select	@FilteredQuery = cast('declare @From binary(10) = cast(@FromValue as binary(10)), @To binary(10) = cast(@ToValue as binary(10));select ' as nvarchar(max)) + @ColumnListChangeDataCapture + '
from cdc.' + quotename('fn_cdc_get_net_changes_' + z.fn_SyncGetChangeDataCaptureInstanceName(@FullTableName)) + '(@From, @To, ''all with merge'') a0
where a0.__$start_lsn > @From
order by ___IsDeleted___ desc'
		end
		if @SyncMethod = 'Snapshot'
		begin
			select	@InitialQuery = cast('select ' as nvarchar(max)) + @ColumnList + ' from ' + @FullTableName + ' a0'
			select	@FilteredQuery = @InitialQuery
		end
	declare @Changed bit;
	select @ConfigID = c.ConfigID,
			@Changed = iif(c.TargetObjectFieldList <> @TargetObjectFieldList or c.TargetObject <> @InterfaceName
							or c.SourceTable <> @FullTableName or c.SourceTable is null or c.SyncFilterID <> @SyncFilterID
							or exists (select c.PublicationID except select @PublisherID), 1, 0)
	from z.SyncConfig c
	where c.Name = @ConfigName;
	if @@rowcount = 0
	begin
		declare @InsertedConfig table (ConfigID int not null);
		insert into z.SyncConfig(Name, PublicationID, InitializationQuery, SyncFilterID, FilteredQuery, SourceTable,
								 FilterField, TargetObject, TargetObjectFieldList, BatchSize, IsActive)
			output inserted.ConfigID into @InsertedConfig
			values(@ConfigName, @PublisherID, @InitialQuery, @SyncFilterID, @FilteredQuery, @FullTableName,
				   @FilterField, @InterfaceName, @TargetObjectFieldList, @BatchSize, @Activate);
		set @ConfigID = (select ConfigID from @InsertedConfig);
		set @NeedInitialize = 1;
		return;
	end

	update z.SyncConfig
		set PublicationID = @PublisherID, IsActive = @Activate, InitializationQuery = @InitialQuery,
			SyncFilterID = @SyncFilterID, FilteredQuery = @FilteredQuery, SourceTable = @FullTableName,
			FilterField = @FilterField, TargetObject = @InterfaceName, TargetObjectFieldList = @TargetObjectFieldList,
			BatchSize = @BatchSize
	where ConfigID = @ConfigID;

	if @NeedInitialize = 1 or (@UpdateAndInitializeWhenNeeded = 1 and @Changed = 1)
	begin
		delete z.SyncProgress where ConfigID = @ConfigID;
		set @NeedInitialize = 1;
	end
end
go
