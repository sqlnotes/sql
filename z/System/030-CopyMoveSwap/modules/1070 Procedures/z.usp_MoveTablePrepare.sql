/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/030-CopyMoveSwap/modules/1070%20Procedures/z.usp_MoveTablePrepare.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/030-CopyMoveSwap/docs/reference/z.usp_MoveTablePrepare.md

Prepares an online Sync-backed table rebuild by creating the replacement shadow table
with all indexes, enabling Change Tracking on the source table, deploying the Sync
interface view and trigger, and registering the publication, config, and progress state.
*/
create or alter procedure z.usp_MoveTablePrepare
(
	@PublicationName nvarchar(128) = null,
	@PublicationID int = null output,
	@TableName nvarchar(max),
	@Replacement nvarchar(max) = null output,
	@FileGroupOrPartitionScheme nvarchar(128) = null,
	@DataCompression varchar(20) = null,
	@BatchSize int = 1500,
	@InitDeltaIntervalInSecond int = 0,
	@SourceTransactionIsolationLevel varchar(32) = 'read committed',
	@DatabaseName nvarchar(max) = null,
	@ConfigID int = null output
)
as
begin
	set nocount, xact_abort on;

	declare	@NormalizedIsolation varchar(32) = lower(nullif(trim(@SourceTransactionIsolationLevel), '')),
			@EffectiveBatchSize int = isnull(@BatchSize, 1500),
			@EffectiveInitDeltaInterval int = isnull(@InitDeltaIntervalInSecond, 0),
			@FilterID int;

	if @NormalizedIsolation is null
		or @NormalizedIsolation = 'read uncommitted'
		or @NormalizedIsolation not in ('read committed', 'repeatable read', 'snapshot', 'serializable')
		throw 50000, '@SourceTransactionIsolationLevel must be read committed, repeatable read, snapshot, or serializable.', 1;
	if @EffectiveBatchSize < 0
		throw 50000, '@BatchSize must be 0 or positive.', 1;
	if @EffectiveInitDeltaInterval < 0
		throw 50000, '@InitDeltaIntervalInSecond must be non-negative.', 1;
	if nullif(trim(@TableName), N'') is null
		or parsename(@TableName, 3) is not null
		or parsename(@TableName, 4) is not null
		throw 50000, '@TableName must identify an existing user table in the target database.', 1;
	if @PublicationName is not null
		and (datalength(@PublicationName) <> datalength(trim(@PublicationName)) or @PublicationName = N'')
		throw 50000, '@PublicationName must not be empty or have leading or trailing whitespace.', 1;
	if @Replacement is not null
		and (
				nullif(trim(@Replacement), N'') is null
				or parsename(@Replacement, 3) is not null
				or parsename(@Replacement, 4) is not null
				or parsename(@Replacement, 1) is null
			)
		throw 50000, '@Replacement must be a valid one- or two-part table name in the same schema as @TableName.', 1;

	select	@FilterID = FilterID
	from z.SyncFilter
	where Name = N'ChangeTracking';
	if @FilterID is null
		throw 50000, 'Run the Sync filter data initializer before preparing a swap.', 1;

	declare	@TargetDatabase sysname = z.fn_ResolveDatabaseName(@DatabaseName);
	if @TargetDatabase is null
		throw 50000, '@DatabaseName must identify an existing online accessible database.', 1;

	declare	@DatabaseExecutor nvarchar(300) = quotename(@TargetDatabase) + N'.sys.sp_executesql',
			@SourceObjectID int, @SourceSchemaID int, @SourceSchema sysname, @SourceTable sysname,
			@HasPrimaryKey bit, @HasTimestampPK bit, @HasUnsupportedTrigger bit,
			@ReqTargetSchema sysname = parsename(@Replacement, 2),
			@TargetTable nvarchar(128) = parsename(@Replacement, 1),
			@ReqTargetSchemaID int, @ReplacementExists bit,
			@UtcNow datetime2(6) = sysutcdatetime(), @UtcStamp nvarchar(22);

	select	@UtcStamp = convert(nvarchar(8), @UtcNow, 112)
						+ replace(convert(nvarchar(8), @UtcNow, 108), N':', N'')
						+ N'_' + right(N'000000' + cast(datepart(microsecond, @UtcNow) as nvarchar(6)), 6);

	exec @DatabaseExecutor	N'
select	@SourceObjectID = t.object_id,
		@SourceSchemaID = t.schema_id,
		@SourceSchema = schema_name(t.schema_id),
		@SourceTable = t.name,
		@HasPrimaryKey = iif(exists (select 1 from sys.indexes i where i.object_id = t.object_id and i.is_primary_key = 1), 1, 0),
		@HasTimestampPK = iif(exists (
										select	1
										from sys.indexes pk
											inner join sys.index_columns pkc on pkc.object_id = pk.object_id and pkc.index_id = pk.index_id and pkc.key_ordinal > 0
											inner join sys.columns c on c.object_id = pkc.object_id and c.column_id = pkc.column_id
										where pk.object_id = t.object_id
											and pk.is_primary_key = 1
											and c.system_type_id = 189
									), 1, 0),
		@HasUnsupportedTrigger = iif(exists (
												select	1
												from sys.triggers tr
													left join sys.sql_modules m on m.object_id = tr.object_id
												where tr.parent_id = t.object_id
													and tr.is_ms_shipped = 0
													and m.definition is null
											), 1, 0)
from sys.tables t
where t.object_id = object_id(@TableName, N''U'');

if @ReqTargetSchema is not null
	select	@ReqTargetSchemaID = schema_id(@ReqTargetSchema);',
							N'@TableName nvarchar(max), @ReqTargetSchema sysname, @SourceObjectID int output, @SourceSchemaID int output, @SourceSchema sysname output, @SourceTable sysname output, @HasPrimaryKey bit output, @HasTimestampPK bit output, @HasUnsupportedTrigger bit output, @ReqTargetSchemaID int output',
							@TableName = @TableName,
							@ReqTargetSchema = @ReqTargetSchema,
							@SourceObjectID = @SourceObjectID output,
							@SourceSchemaID = @SourceSchemaID output,
							@SourceSchema = @SourceSchema output,
							@SourceTable = @SourceTable output,
							@HasPrimaryKey = @HasPrimaryKey output,
							@HasTimestampPK = @HasTimestampPK output,
							@HasUnsupportedTrigger = @HasUnsupportedTrigger output,
							@ReqTargetSchemaID = @ReqTargetSchemaID output;

	if @SourceObjectID is null
		throw 50000, '@TableName must identify an existing user table in the target database.', 1;
	if @HasPrimaryKey = 0
		throw 50000, 'Source table must have a primary key for Change Tracking swap.', 1;
	if @HasTimestampPK = 1
		throw 50000, 'Source table requires a non-timestamp primary key for Change Tracking swap.', 1;
	if @HasUnsupportedTrigger = 1
		throw 50000, 'Source table has encrypted or non-T-SQL DML triggers that cannot be scripted and recreated.', 1;
	if @ReqTargetSchema is not null and isnull(@ReqTargetSchemaID, -1) <> @SourceSchemaID
		throw 50000, '@TableName and @Replacement must be in the same schema.', 1;

	declare	@QuotedSource nvarchar(520) = quotename(@SourceSchema) + N'.' + quotename(@SourceTable),
			@QuotedReplacement nvarchar(520),
			@QuotedInterface nvarchar(520),
			@QuotedTrigger nvarchar(520),
			@SwapSuffix nvarchar(30) = N'_Swap_' + @UtcStamp,
			@SuffixCounter int = 0,
			@CheckExistsSQL nvarchar(max) = N'
select	@ReplacementExists = iif(
									object_id(@QuotedReplacement) is not null
									or object_id(@QuotedInterface) is not null
									or object_id(@QuotedTrigger) is not null,
									1,
									0
								);',
			@CheckExistsParams nvarchar(300) = N'@QuotedReplacement nvarchar(520), @QuotedInterface nvarchar(520), @QuotedTrigger nvarchar(520), @ReplacementExists bit output';

	if len(@QuotedSource) > 256
		throw 50000, 'Quoted @TableName exceeds supported 256-character length.', 1;

	if @Replacement is null
	begin
		while 1 = 1
		begin
			declare	@ExtraSuffix nvarchar(16) = iif(@SuffixCounter = 0, N'', N'_' + cast(@SuffixCounter as nvarchar(10)));
			select	@TargetTable = left(@SourceTable, 110 - len(@SwapSuffix) - len(@ExtraSuffix)) + @SwapSuffix + @ExtraSuffix;
			select	@QuotedReplacement = quotename(@SourceSchema) + N'.' + quotename(@TargetTable),
					@QuotedInterface = quotename(@SourceSchema) + N'.' + quotename(N'v_' + @TargetTable + N'_z_Interface'),
					@QuotedTrigger = quotename(@SourceSchema) + N'.' + quotename(N'TRI_v_' + @TargetTable + N'_z_Interface');

			exec @DatabaseExecutor	@CheckExistsSQL, @CheckExistsParams,
									@QuotedReplacement = @QuotedReplacement,
									@QuotedInterface = @QuotedInterface,
									@QuotedTrigger = @QuotedTrigger,
									@ReplacementExists = @ReplacementExists output;

			if @ReplacementExists = 0
				break;
			select	@SuffixCounter += 1;
		end;
	end
	else
	begin
		if len(@TargetTable) > 110
			throw 50000, '@Replacement table name cannot exceed 110 characters because generated interface trigger names must fit within 128 characters.', 1;

		select	@QuotedReplacement = quotename(@SourceSchema) + N'.' + quotename(@TargetTable),
				@QuotedInterface = quotename(@SourceSchema) + N'.' + quotename(N'v_' + @TargetTable + N'_z_Interface'),
				@QuotedTrigger = quotename(@SourceSchema) + N'.' + quotename(N'TRI_v_' + @TargetTable + N'_z_Interface');

		exec @DatabaseExecutor	@CheckExistsSQL, @CheckExistsParams,
								@QuotedReplacement = @QuotedReplacement,
								@QuotedInterface = @QuotedInterface,
								@QuotedTrigger = @QuotedTrigger,
								@ReplacementExists = @ReplacementExists output;

		if @ReplacementExists = 1
			throw 50000, 'Target replacement table or interface object already exists in the source schema.', 1;
	end;

	if len(@QuotedReplacement) > 256 or len(@QuotedInterface) > 256
		throw 50000, 'Quoted replacement or interface name exceeds supported 256-character length.', 1;

	declare	@SyncDbParam sysname = iif(db_id(@TargetDatabase) = db_id(), null, @TargetDatabase),
			@AutoPubPrefix nvarchar(90) = left(N'Swap_' + isnull(nullif(trim(@TargetDatabase), N''), N'DB') + N'_' + @SourceSchema + N'_' + @SourceTable, 90);

	begin try
		-- 1. Resolve or register the same-instance SyncConnection and swap SyncPublication.
		declare	@ConnectionID int;
		exec z.usp_MoveEnsurePublication	@TargetDatabase = @TargetDatabase,
											@CampaignKind = N'MoveTable',
											@NormalizedIsolation = @NormalizedIsolation,
											@AutoNamePrefix = @AutoPubPrefix,
											@PublicationName = @PublicationName output,
											@PublicationID = @PublicationID output,
											@ConnectionID = @ConnectionID output;

		if exists (
						select	1
						from z.SyncConfig c
							inner join z.SyncPublication pub on pub.PublicationID = c.PublicationID
							inner join z.SyncProgress g on g.ConfigID = c.ConfigID
						where pub.SourceConnectionID = @ConnectionID
							and c.IsActive = 1
							and pub.IsActive = 1
							and try_convert(nvarchar(520), c.Param1) collate Latin1_General_100_BIN2 = @QuotedSource collate Latin1_General_100_BIN2
							and try_convert(nvarchar(50), g.Param5) = N'Prepared'
					)
			throw 50000, 'An active prepared swap already exists for this source table.', 1;

		-- 3. Create the replacement shadow table upfront with all indexes and storage/compression options.
		exec z.usp_CopyTableSchema	@FullSourceTableName = @QuotedSource,
									@FullTargetTableName = @QuotedReplacement,
									@FileGroupOrPartitionScheme = @FileGroupOrPartitionScheme,
									@DataCompression = @DataCompression,
									@CopyIdentity = 1,
									@CopyTableSchema = 1,
									@CopyIndexes = 1,
									@CopyXMLIndexes = 1,
									@CopyDefault = 1,
									@DropTargetTableIfExists = 0,
									@DatabaseName = @TargetDatabase;

		-- 4. Enable table-level Change Tracking; let SQL Server raise its native error if DB-level CT is disabled.
		exec @DatabaseExecutor	N'
if not exists (select 1 from sys.change_tracking_tables where object_id = object_id(@QuotedSource))
begin
	declare	@SQL nvarchar(max) = N''alter table '' + @QuotedSource + N'' enable change_tracking;'';
	exec(@SQL);
end;',
								N'@QuotedSource nvarchar(520)',
								@QuotedSource = @QuotedSource;

		-- 5. Generate and deploy only the Sync interface view and INSTEAD OF INSERT trigger.
		declare	@CreateSchema nvarchar(max), @CreateTable nvarchar(max),
				@CreateInterface nvarchar(max), @CreateTrigger nvarchar(max);
		exec z.usp_SyncGenerateScripts	@FullTableName = @QuotedSource,
										@SourceDatabaseName = @SyncDbParam,
										@TargetTableName = @QuotedReplacement,
										@CreateSchema = @CreateSchema output,
										@CreateTable = @CreateTable output,
										@CreateInterface = @CreateInterface output,
										@CreateTrigger = @CreateTrigger output;

		exec @DatabaseExecutor @CreateInterface;
		exec @DatabaseExecutor @CreateTrigger;

		-- 6. Build ChangeTracking initial and delta scripts and register SyncConfig + SyncProgress.
		create table #SwapTableSchema(
										ObjectID int null, SchemaName nvarchar(128) null, ObjectName nvarchar(128) null, ColumnName nvarchar(128) null, ColumnID int null,
										PrimaryKeyOrder int null, DataLength smallint not null, DataType nvarchar(171) null, IsNullable bit null, ReadOnly bit null,
										CollationName sysname null, IsIdentity bit null, IsComputed bit null, ComputedColumnDefinition nvarchar(max) null, IsTimestamp bit null,
										SystemType nvarchar(128) null, UserType nvarchar(128) null, MaxLength smallint not null, DataTypeByUserType nvarchar(171) null,
										IsLeadingIndexKey bit not null, LeadingIndexName nvarchar(128) null
									);
		insert into #SwapTableSchema
			exec z.usp_SyncGetTableSchema @DatabaseName = @SyncDbParam, @TableName = @QuotedSource;

		delete from #SwapTableSchema
		where IsTimestamp = 1
			or (IsComputed = 1 and PrimaryKeyOrder = 0);

		declare	@ColumnList nvarchar(max), @ColumnListChangeTracking nvarchar(max),
				@InitialScript nvarchar(max), @FilteredScript nvarchar(max),
				@FirstPkColumn nvarchar(258);

		select top (1) @FirstPkColumn = quotename(ColumnName)
		from #SwapTableSchema
		where PrimaryKeyOrder > 0
		order by ColumnID;

		select	@ColumnList = (
								select	N'a0.' + quotename(ColumnName) + N','
								from #SwapTableSchema
								order by ColumnID
								for xml path(''), type
							).value('.', 'nvarchar(max)') + N'cast(0 as bit) __$IsDeleted',
				@ColumnListChangeTracking = (
												select	iif(PrimaryKeyOrder > 0, N'isnull(a0.' + quotename(ColumnName) + N', ct.' + quotename(ColumnName) + N') as ' + quotename(ColumnName), N'a0.' + quotename(ColumnName)) + N','
												from #SwapTableSchema
												order by ColumnID
												for xml path(''), type
											).value('.', 'nvarchar(max)')
											+ N'cast(case when ct.SYS_CHANGE_OPERATION = ''D'' or a0.' + @FirstPkColumn + N' is null then 1 else 0 end as bit) __$IsDeleted';

		select	@InitialScript = N'select ' + @ColumnList + N' from ' + @QuotedSource + N' a0;',
				@FilteredScript = N'select ' + @ColumnListChangeTracking + N'
from changetable(changes ' + @QuotedSource + N', @Param3Bigint) ct
	left outer join ' + @QuotedSource + N' a0 on '
								+ stuff((
											select	N' and a0.' + quotename(ColumnName) + N' = ct.' + quotename(ColumnName)
											from #SwapTableSchema
											where PrimaryKeyOrder > 0
											order by ColumnID
											for xml path(''), type
										).value('.', 'nvarchar(max)'), 1, 5, N'') + N'
order by ct.SYS_CHANGE_VERSION, __$IsDeleted desc;';

		select	@ConfigID = next value for z.SeqSyncConfig;
		declare	@ConfigName nvarchar(300) = z.fn_SyncGetConfigName(@PublicationID, @QuotedReplacement);
		if exists (select 1 from z.SyncConfig where Name = @ConfigName)
			select	@ConfigName = left(@ConfigName, 279) + N'-' + cast(@ConfigID as nvarchar(20));

		insert into z.SyncConfig(
									ConfigID, PublicationID, Name, InitializationScript, FilterID, FilteredScript,
									Param1, Param2, TargetObject, BatchSize, InitDeltaIntervalInSecond, IsActive
								)
			values(
					@ConfigID, @PublicationID, @ConfigName, @InitialScript, @FilterID, @FilteredScript,
					@QuotedSource, @QuotedReplacement, @QuotedInterface, @EffectiveBatchSize, @EffectiveInitDeltaInterval, 1
				);

		declare	@Now datetime2(7) = sysdatetime();
		exec z.usp_UpdateSyncProgress	@ConfigID = @ConfigID,
										@Param5 = N'Prepared',
										@EndDate = @Now,
										@IsInitializationCompleted = 0;

		select	@Replacement = @QuotedReplacement;
	end try
	begin catch
		throw;
	end catch;
end
go
