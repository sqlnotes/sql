/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/modules/1070%20Procedures/z.usp_SyncGenerateConfig.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/docs/reference/z.usp_SyncGenerateConfig.md

Generates or updates a z.SyncConfig row and refreshes stored target DDL scripts.
*/
create or alter procedure z.usp_SyncGenerateConfig
(
	@PublicationID int,
	@FullTableName nvarchar(520),
	@ConfigID int = null output,
	@NeedInitialize bit = 0 output,
	@UpdateAndInitializeWhenNeeded bit = 1,
	@Activate bit = 1,
	@SyncMethod varchar(100) = 'RowVersion',
	@SourceDatabaseName sysname = null,
	@UseVarcharDateTime bit = 0,
	@AlternatePrimaryKey varchar(3000) = null,
	@GenerateInitializationScript bit = 1,
	@TargetTableName nvarchar(520) = null,
	@InitDeltaIntervalInSecond int = null
)
as
begin
	set nocount, xact_abort on;

	if @SyncMethod is null or @SyncMethod not in ('ChangeTracking', 'ChangeDataCapture', 'RowVersion', 'Snapshot')
		throw 50000, 'SyncMethod must be ChangeTracking, ChangeDataCapture, RowVersion, or Snapshot.', 1;

	declare	@FilterID int, @SourceConnectionString nvarchar(max);
	select @FilterID = FilterID from z.SyncFilter where Name = @SyncMethod;
	if @FilterID is null
		throw 50000, 'Run the Sync filter data initializer before generating a config.', 1;

	if @SourceDatabaseName is null
	begin
		select	@SourceDatabaseName = sc.DatabaseName, @SourceConnectionString = sc.ConnectionString
		from z.SyncPublication p
			inner join z.SyncConnection sc on sc.ConnectionID = p.SourceConnectionID
		where p.PublicationID = @PublicationID;
		if @@rowcount = 0
			throw 50000, 'Could not find the Sync publication.', 1;
		if @SourceConnectionString is not null
			throw 50000, 'Config generation supports only local same-instance source databases.', 1;
	end;

	declare	@ResolvedSourceDb sysname = z.fn_ResolveDatabaseName(@SourceDatabaseName);
	if @ResolvedSourceDb is null
		throw 50000, '@SourceDatabaseName must identify an existing online accessible database.', 1;
	select	@SourceDatabaseName = @ResolvedSourceDb;

	declare	@SourceProc nvarchar(300) = quotename(@ResolvedSourceDb) + N'.sys.sp_executesql',
			@SchemaName sysname, @TableName sysname;
	exec @SourceProc N'select @SchemaName = object_schema_name(object_id(@FullTableName)), @TableName = object_name(object_id(@FullTableName));',
					N'@FullTableName nvarchar(520), @SchemaName sysname output, @TableName sysname output',
					@FullTableName = @FullTableName, @SchemaName = @SchemaName output, @TableName = @TableName output;
	if @TableName is null
	begin
		declare @Msg nvarchar(2048) = N'Could not find source table ' + isnull(@FullTableName, N'<null>') + N'.';
		throw 50000, @Msg, 1;
	end;

	declare	@TargetSchemaName sysname = @SchemaName,
			@TargetObjectName sysname = @TableName;
	if nullif(trim(@TargetTableName), N'') is not null
	begin
		if parsename(@TargetTableName, 3) is not null or parsename(@TargetTableName, 4) is not null or parsename(@TargetTableName, 1) is null
			throw 50000, 'Invalid @TargetTableName. Use [Schema].[Table] or [Table] without a database or server name.', 1;
		select	@TargetSchemaName = isnull(parsename(@TargetTableName, 2), N'dbo'),
				@TargetObjectName = parsename(@TargetTableName, 1);
	end;

	declare	@QuotedTableName nvarchar(520) = quotename(@SchemaName) + N'.' + quotename(@TableName),
			@TargetQuotedTableName nvarchar(520) = quotename(@TargetSchemaName) + N'.' + quotename(@TargetObjectName),
			@InterfaceName nvarchar(520) = quotename(@TargetSchemaName) + N'.' + quotename(N'v_' + @TargetObjectName + N'_z_Interface'),
			@TriggerName nvarchar(520) = quotename(@TargetSchemaName) + N'.' + quotename(N'TRI_v_' + @TargetObjectName + N'_z_Interface');
	if @InterfaceName is null or @TriggerName is null or len(@InterfaceName) > 256
		throw 50000, 'Target interface or trigger name exceeds supported length.', 1;

	select	@ConfigID = null;

	declare	@ConfigName nvarchar(300) = z.fn_SyncGetConfigName(@PublicationID, @TargetQuotedTableName),
			@ColumnList nvarchar(max), @ColumnListChangeTracking nvarchar(max), @ColumnListChangeDataCapture nvarchar(max),
			@InitialScript nvarchar(max), @FilteredScript nvarchar(max), @BatchSize int = 1500,
			@Param1 sql_variant = @QuotedTableName,
			@Param2 sql_variant, @RowVersionColumn nvarchar(258), @LeadingIndexName nvarchar(128);

	create table #TargetDefinition(ObjectID int null, SchemaName nvarchar(128) null, ObjectName nvarchar(128) null, ColumnName nvarchar(128) null, ColumnID int null, PrimaryKeyOrder int null, DataLength smallint not null, DataType nvarchar(171) null, IsNullable bit null, ReadOnly bit null, CollationName sysname null, IsIdentity bit null, IsComputed bit null, ComputedColumnDefinition nvarchar(max) null, IsTimestamp bit null, SystemType nvarchar(128) null, UserType nvarchar(128) null, MaxLength smallint not null, DataTypeByUserType nvarchar(171) null, IsLeadingIndexKey bit not null, LeadingIndexName nvarchar(128) null);
	insert into #TargetDefinition
		exec z.usp_SyncGetTableSchema @DatabaseName = @SourceDatabaseName, @TableName = @QuotedTableName;
	if @SyncMethod = 'RowVersion'
	begin
		select	@Param2 = ColumnName, @RowVersionColumn = quotename(ColumnName), @LeadingIndexName = LeadingIndexName
		from #TargetDefinition
		where IsTimestamp = 1
			and IsLeadingIndexKey = 1;
		if @RowVersionColumn is null or @LeadingIndexName is null
			throw 50000, 'RowVersion sync method requires an indexed rowversion or timestamp column (leading key of an enabled, unfiltered rowstore index) on the source table.', 1;
	end;
	delete t
	from #TargetDefinition t
	where t.IsTimestamp = 1
		or (
				t.IsComputed = 1
				and t.PrimaryKeyOrder = 0
				and (
						@AlternatePrimaryKey is null
						or not exists (
											select	1
											from string_split(@AlternatePrimaryKey, ',') a
											where trim(a.value) <> ''
												and isnull(parsename(trim(a.value), 1), trim(a.value)) collate database_default = t.ColumnName collate database_default
									  )
					)
			);

	select @ColumnList = (
		select
			case when @UseVarcharDateTime = 1 and (DataType like 'datetime%' or DataType like 'time%')
				then N'convert(varchar(100), a0.' + quotename(ColumnName) + N', 121) as ' + quotename(ColumnName)
				else N'a0.' + quotename(ColumnName)
			end + N','
		from #TargetDefinition
		order by ColumnID
		for xml path(''), type
	).value('.', 'nvarchar(max)') + N'cast(0 as bit) __$IsDeleted';

	select @ColumnListChangeTracking = (
		select
			case when @UseVarcharDateTime = 1 and (DataType like 'datetime%' or DataType like 'time%')
				then N'convert(varchar(100), ' + iif(PrimaryKeyOrder > 0, N'isnull(a0.' + quotename(ColumnName) + N', ct.' + quotename(ColumnName) + N')', N'a0.' + quotename(ColumnName)) + N', 121) as ' + quotename(ColumnName)
				else iif(PrimaryKeyOrder > 0, N'isnull(a0.' + quotename(ColumnName) + N', ct.' + quotename(ColumnName) + N') as ' + quotename(ColumnName), N'a0.' + quotename(ColumnName))
			end + N','
		from #TargetDefinition
		order by ColumnID
		for xml path(''), type
	).value('.', 'nvarchar(max)') + N'cast(case when ct.SYS_CHANGE_OPERATION = ''D'' or a0.' + (select top 1 quotename(ColumnName) from #TargetDefinition where PrimaryKeyOrder > 0 order by ColumnID) + N' is null then 1 else 0 end as bit) __$IsDeleted';

	select @ColumnListChangeDataCapture = (
		select
			case when @UseVarcharDateTime = 1 and (DataType like 'datetime%' or DataType like 'time%')
				then N'convert(varchar(100), a0.' + quotename(ColumnName) + N', 121) as ' + quotename(ColumnName)
				else N'a0.' + quotename(ColumnName)
			end + N','
		from #TargetDefinition
		order by ColumnID
		for xml path(''), type
	).value('.', 'nvarchar(max)') + N'cast(case when a0.__$operation = 1 then 1 else 0 end as bit) __$IsDeleted';

	if @SyncMethod = 'RowVersion'
	begin
		select	@InitialScript = N'select ' + @ColumnList + N' from ' + @QuotedTableName + N' a0;',
				@FilteredScript = N'select ' + @ColumnList + N' from ' + @QuotedTableName + N' a0 with (forceseek, index(' + quotename(@LeadingIndexName) + N')) where a0.' + @RowVersionColumn + N' > cast(@Param3 as binary(8)) and a0.' + @RowVersionColumn + N' <= cast(@Param4 as binary(8)) option (use hint(''DISABLE_OPTIMIZED_NESTED_LOOP''));';
	end
	else if @SyncMethod = 'ChangeTracking'
	begin
		select	@InitialScript = N'select ' + @ColumnList + N' from ' + @QuotedTableName + N' a0;',
				@FilteredScript = N'select ' + @ColumnListChangeTracking + N'
from changetable(changes ' + @QuotedTableName + N', @Param3Bigint) ct
	left outer join ' + @QuotedTableName + N' a0 on ' + stuff((select N' and a0.' + quotename(ColumnName) + N' = ct.' + quotename(ColumnName) from #TargetDefinition where PrimaryKeyOrder > 0 order by ColumnID for xml path(''), type).value('.', 'nvarchar(max)'), 1, 5, N'') + N'
order by ct.SYS_CHANGE_VERSION, __$IsDeleted desc;';
	end
	else if @SyncMethod = 'ChangeDataCapture'
	begin
		select	@InitialScript = N'select ' + @ColumnList + N' from ' + @QuotedTableName + N' a0;',
				@FilteredScript = N'select ' + @ColumnListChangeDataCapture + N'
from (select 1 HasRange where cast(@Param3 as binary(10)) <= cast(@Param4 as binary(10))) g
	cross apply cdc.' + quotename(N'fn_cdc_get_net_changes_' + z.fn_SyncGetChangeDataCaptureInstanceName(@QuotedTableName)) + N'(cast(@Param3 as binary(10)), cast(@Param4 as binary(10)), ''all with merge'') a0
order by a0.__$start_lsn, __$IsDeleted desc;';
	end
	else if @SyncMethod = 'Snapshot'
	begin
		select	@InitialScript = N'select ' + @ColumnList + N' from ' + @QuotedTableName + N' a0;',
				@FilteredScript = N'select ' + @ColumnList + N' from ' + @QuotedTableName + N' a0;';
	end;

	declare	@Changed bit = 0, @IsNew bit = 0,
			@CreateSchema nvarchar(max), @CreateTable nvarchar(max),
			@CreateInterface nvarchar(max), @CreateTrigger nvarchar(max);
	select	@ConfigID = c.ConfigID,
			@Changed = iif(exists (select c.InitializationScript except select @InitialScript)
							or c.FilteredScript <> @FilteredScript or c.TargetObject <> @InterfaceName
							or c.FilterID <> @FilterID or c.PublicationID <> @PublicationID
							or exists (select c.Param1 except select @Param1)
							or exists (select c.Param2 except select @Param2), 1, 0)
	from z.SyncConfig c
	where c.Name = @ConfigName;
	if @@rowcount = 0
		select @IsNew = 1;

	if @GenerateInitializationScript = 1
		exec z.usp_SyncGenerateScripts	@FullTableName = @QuotedTableName, @SourceDatabaseName = @SourceDatabaseName,
										@TargetTableName = @TargetQuotedTableName,
										@CreateSchema = @CreateSchema output, @CreateTable = @CreateTable output,
										@CreateInterface = @CreateInterface output, @CreateTrigger = @CreateTrigger output,
										@AlternatePrimaryKey = @AlternatePrimaryKey, @UseVarcharDateTime = @UseVarcharDateTime;

	if @SyncMethod = 'ChangeTracking'
		exec z.usp_SyncEnableChangeTracking @DatabaseName = @SourceDatabaseName, @TableName = @QuotedTableName;
	else if @SyncMethod = 'ChangeDataCapture'
		exec z.usp_SyncEnableChangeDataCapture @DatabaseName = @SourceDatabaseName, @TableName = @QuotedTableName;

	begin tran;
	if @IsNew = 1
	begin
		select @ConfigID = next value for z.SeqSyncConfig, @NeedInitialize = 1;
		insert into z.SyncConfig(ConfigID, Name, PublicationID, InitializationScript, FilterID, FilteredScript, Param1, Param2, TargetObject, BatchSize, InitDeltaIntervalInSecond, IsActive)
			values(@ConfigID, @ConfigName, @PublicationID, @InitialScript, @FilterID, @FilteredScript, @Param1, @Param2, @InterfaceName, @BatchSize, isnull(@InitDeltaIntervalInSecond, 0), @Activate);
	end
	else
	begin
		update z.SyncConfig
			set PublicationID = @PublicationID, IsActive = @Activate, InitializationScript = @InitialScript,
				FilterID = @FilterID, FilteredScript = @FilteredScript, Param1 = @Param1, Param2 = @Param2,
				TargetObject = @InterfaceName, InitDeltaIntervalInSecond = isnull(@InitDeltaIntervalInSecond, InitDeltaIntervalInSecond)
		where ConfigID = @ConfigID;

		if @NeedInitialize = 1 or (@UpdateAndInitializeWhenNeeded = 1 and @Changed = 1)
		begin
			delete z.SyncProgress where ConfigID = @ConfigID;
			select @NeedInitialize = 1;
		end;
	end;

	if @GenerateInitializationScript = 1
	begin
		;with s as
		(
			select ScriptOrder, Script
			from (values
				(1, @CreateSchema),
				(2, @CreateTable),
				(3, @CreateInterface),
				(4, @CreateTrigger)
			) s(ScriptOrder, Script)
		),
		t as
		(
			select *
			from z.SyncSubscriptionInitializationScript t
			where t.PublicationID = @PublicationID and t.ConfigID = @ConfigID
		)
		merge t
		using s on t.ScriptOrder = s.ScriptOrder
		when not matched then
			insert (PublicationID, ConfigID, ScriptOrder, Script)
			values (@PublicationID, @ConfigID, s.ScriptOrder, s.Script)
		when matched and t.Script <> s.Script then
			update set t.Script = s.Script
		when not matched by source then
			delete;
	end;
	commit;
end
go
