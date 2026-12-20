/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/modules/1070%20Procedures/z.usp_SyncGenerateScripts.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/docs/reference/z.usp_SyncGenerateScripts.md

Generates four additive target DDL scripts for a Sync table without executing them.
*/
create or alter procedure z.usp_SyncGenerateScripts
(
	@FullTableName nvarchar(520),
	@SourceDatabaseName sysname = null,
	@TargetTableName nvarchar(520) = null,
	@CreateSchema nvarchar(max) = null output,
	@CreateTable nvarchar(max) = null output,
	@CreateInterface nvarchar(max) = null output,
	@CreateTrigger nvarchar(max) = null output,
	@AlternatePrimaryKey varchar(3000) = null,
	@UseVarcharDateTime bit = 0
)
as
begin
	set nocount, xact_abort on;
	if nullif(trim(@FullTableName), N'') is null
		throw 50000, 'Table name is required.', 1;

	declare	@ResolvedSourceDb sysname = z.fn_ResolveDatabaseName(@SourceDatabaseName);
	if @ResolvedSourceDb is null
		throw 50000, '@SourceDatabaseName must identify an existing online accessible database.', 1;
	select	@SourceDatabaseName = @ResolvedSourceDb;

	declare	@SourceProc nvarchar(300) = quotename(@ResolvedSourceDb) + N'.sys.sp_executesql',
			@SchemaName sysname, @TableName sysname, @ObjectID int;
	exec @SourceProc N'select @ObjectID = object_id(@FullTableName), @SchemaName = object_schema_name(object_id(@FullTableName)), @TableName = object_name(object_id(@FullTableName));',
					N'@FullTableName nvarchar(520), @ObjectID int output, @SchemaName sysname output, @TableName sysname output',
					@FullTableName = @FullTableName, @ObjectID = @ObjectID output, @SchemaName = @SchemaName output, @TableName = @TableName output;
	if @ObjectID is null
	begin
		declare @Msg nvarchar(2048) = N'Could not find object ' + isnull(@FullTableName, N'<null>') + N'.';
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

	declare	@SourceQuotedTableName nvarchar(520) = quotename(@SchemaName) + N'.' + quotename(@TableName),
			@TargetQuotedTableName nvarchar(520) = quotename(@TargetSchemaName) + N'.' + quotename(@TargetObjectName),
			@InterfaceName nvarchar(520) = quotename(@TargetSchemaName) + N'.' + quotename(N'v_' + @TargetObjectName + N'_z_Interface'),
			@TriggerName nvarchar(520) = quotename(@TargetSchemaName) + N'.' + quotename(N'TRI_v_' + @TargetObjectName + N'_z_Interface'),
			@UseCustomNaming bit = 0;
	exec @SourceProc	N'select @UseCustomNaming = iif(@TargetSchemaName = @SchemaName and @TargetObjectName = @TableName, 0, 1);',
						N'@SchemaName sysname, @TableName sysname, @TargetSchemaName sysname, @TargetObjectName sysname, @UseCustomNaming bit output',
						@SchemaName = @SchemaName, @TableName = @TableName,
						@TargetSchemaName = @TargetSchemaName, @TargetObjectName = @TargetObjectName,
						@UseCustomNaming = @UseCustomNaming output;
	if @InterfaceName is null or @TriggerName is null
		throw 50000, 'Target table name is too long to generate interface and trigger names.', 1;

	declare @TargetFullTableLiteral nvarchar(max) = N'N''' + replace(@TargetQuotedTableName, N'''', N'''''') + N'''';

	select @CreateSchema = N'if schema_id(N' + quotename(@TargetSchemaName, '''') + N') is null
	exec(N''create schema ' + replace(quotename(@TargetSchemaName), '''', '''''') + N''');';

	create table #TableSchema (ObjectID int null, SchemaName nvarchar(128) null, ObjectName nvarchar(128) null, ColumnName nvarchar(128) null, ColumnID int null, PrimaryKeyOrder int null, DataLength smallint not null, DataType nvarchar(171) null, IsNullable bit null, ReadOnly bit null, CollationName sysname null, IsIdentity bit null, IsComputed bit null, ComputedColumnDefinition nvarchar(max) null, IsTimestamp bit null, SystemType nvarchar(128) null, UserType nvarchar(128) null, MaxLength smallint not null, DataTypeByUserType nvarchar(171) null, IsLeadingIndexKey bit not null, LeadingIndexName nvarchar(128) null);
	insert into #TableSchema
		exec z.usp_SyncGetTableSchema @DatabaseName = @SourceDatabaseName, @TableName = @SourceQuotedTableName;

	create table #SourceColumnExtra (ColumnID int not null, BaseTypeName nvarchar(128) not null, Precision tinyint not null, Scale tinyint not null, DefaultName nvarchar(128) null, TargetDefaultName nvarchar(128) null, DefaultDefinition nvarchar(max) null);
	declare @ColumnExtraSQL nvarchar(max) = N'
	select	cast(c.column_id as int) ColumnID,
			isnull(type_name(c.system_type_id), type_name(c.user_type_id)) collate database_default BaseTypeName,
			c.precision Precision,
			c.scale Scale,
			dc.name collate database_default DefaultName,
			null TargetDefaultName,
			dc.definition collate database_default DefaultDefinition
	from sys.columns c
		left join sys.default_constraints dc on dc.parent_object_id = c.object_id and dc.parent_column_id = c.column_id
	where c.object_id = @ObjectID;';
	insert into #SourceColumnExtra (ColumnID, BaseTypeName, Precision, Scale, DefaultName, TargetDefaultName, DefaultDefinition)
		exec @SourceProc @ColumnExtraSQL, N'@ObjectID int', @ObjectID = @ObjectID;

	update e
		set TargetDefaultName = iif(@UseCustomNaming = 0, e.DefaultName, z.fn_GetExpectedName('Default', @TargetSchemaName, @TargetObjectName, t.ColumnName, null, null))
	from #SourceColumnExtra e
		inner join #TableSchema t on t.ColumnID = e.ColumnID
	where e.DefaultName is not null;

	create table #SourceIndexes (IndexID int not null, SourceName nvarchar(128) not null, TargetName nvarchar(128) null, TypeDesc nvarchar(60) not null, IsPrimaryKey bit not null, IsUniqueConstraint bit not null, IsUnique bit not null, IsPadded bit not null, IgnoreDupKey bit not null, IndexFillFactor tinyint not null, FilterDefinition nvarchar(max) null, KeyCols nvarchar(max) null, RawKeyCols nvarchar(max) null, IncludeCols nvarchar(max) null, CompressionDesc nvarchar(60) null);
	declare @IndexSQL nvarchar(max) = N'
	select	i.index_id IndexID,
			i.name collate database_default SourceName,
			null TargetName,
			i.type_desc collate database_default TypeDesc,
			i.is_primary_key IsPrimaryKey,
			i.is_unique_constraint IsUniqueConstraint,
			i.is_unique IsUnique,
			i.is_padded IsPadded,
			i.ignore_dup_key IgnoreDupKey,
			i.fill_factor IndexFillFactor,
			i.filter_definition collate database_default FilterDefinition,
			k.KeyCols,
			k.RawKeyCols,
			inc.IncludeCols,
			comp.CompressionDesc
	from sys.indexes i
		outer apply (
			select	stuff((
						select N'', '' + quotename(c.name) + case when ic.is_descending_key = 1 then N'' desc'' else N'''' end
						from sys.index_columns ic
							inner join sys.columns c on c.object_id = ic.object_id and c.column_id = ic.column_id
						where ic.object_id = i.object_id and ic.index_id = i.index_id and ic.is_included_column = 0 and ic.key_ordinal > 0
						order by ic.key_ordinal
						for xml path(''''), type
					).value(''.'', ''nvarchar(max)''), 1, 2, N'''') KeyCols,
					stuff((
						select N'','' + (c.name collate database_default)
						from sys.index_columns ic
							inner join sys.columns c on c.object_id = ic.object_id and c.column_id = ic.column_id
						where ic.object_id = i.object_id and ic.index_id = i.index_id and ic.is_included_column = 0 and ic.key_ordinal > 0
						order by ic.key_ordinal
						for xml path(''''), type
					).value(''.'', ''nvarchar(max)''), 1, 1, N'''') RawKeyCols
		) k
		outer apply (
			select stuff((
				select N'', '' + quotename(c.name)
				from sys.index_columns ic
					inner join sys.columns c on c.object_id = ic.object_id and c.column_id = ic.column_id
				where ic.object_id = i.object_id and ic.index_id = i.index_id and ic.is_included_column = 1
				order by ic.index_column_id
				for xml path(''''), type
			).value(''.'', ''nvarchar(max)''), 1, 2, N'''') IncludeCols
		) inc
		outer apply (
			select top 1 nullif(lower(p.data_compression_desc) collate database_default, N''none'') CompressionDesc
			from sys.partitions p
			where p.object_id = i.object_id and p.index_id = i.index_id
			order by p.partition_number
		) comp
	where i.object_id = @ObjectID and i.index_id > 0 and i.is_hypothetical = 0 and i.is_disabled = 0 and i.type in (1, 2, 5, 6);';
	insert into #SourceIndexes (IndexID, SourceName, TargetName, TypeDesc, IsPrimaryKey, IsUniqueConstraint, IsUnique, IsPadded, IgnoreDupKey, IndexFillFactor, FilterDefinition, KeyCols, RawKeyCols, IncludeCols, CompressionDesc)
		exec @SourceProc @IndexSQL, N'@ObjectID int', @ObjectID = @ObjectID;

	create table #SourceUniqueIndexColumns (IndexID int not null, KeyOrdinal int not null, ColumnID int not null);
	declare @UniqueIndexColSQL nvarchar(max) = N'
	select	i.index_id IndexID,
			cast(ic.key_ordinal as int) KeyOrdinal,
			cast(ic.column_id as int) ColumnID
	from sys.indexes i
		inner join sys.index_columns ic on ic.object_id = i.object_id and ic.index_id = i.index_id and ic.is_included_column = 0 and ic.key_ordinal > 0
	where i.object_id = @ObjectID
		and i.index_id > 0
		and i.is_hypothetical = 0
		and i.is_disabled = 0
		and i.type in (1, 2)
		and i.is_unique = 1
		and i.filter_definition is null;';
	insert into #SourceUniqueIndexColumns (IndexID, KeyOrdinal, ColumnID)
		exec @SourceProc @UniqueIndexColSQL, N'@ObjectID int', @ObjectID = @ObjectID;

	update #SourceIndexes
		set TargetName = case
							when @UseCustomNaming = 0 then SourceName
							when IsPrimaryKey = 1 then z.fn_GetExpectedName('PrimaryKey', @TargetSchemaName, @TargetObjectName, null, null, null)
							when IsUniqueConstraint = 1 then z.fn_GetExpectedName('UniqueKey', @TargetSchemaName, @TargetObjectName, RawKeyCols, null, null)
							when TypeDesc = N'CLUSTERED COLUMNSTORE' then z.fn_GetExpectedName('CLUSTERED COLUMNSTORE', @TargetSchemaName, @TargetObjectName, null, null, null)
							when TypeDesc = N'NONCLUSTERED COLUMNSTORE' then z.fn_GetExpectedName('NONCLUSTERED COLUMNSTORE', @TargetSchemaName, @TargetObjectName, null, null, null)
							else z.fn_GetExpectedName('Index', @TargetSchemaName, @TargetObjectName, RawKeyCols, null, null)
						end;

	if @UseCustomNaming = 1
	begin
		declare	@DupIndexID int, @BaseName nvarchar(128), @CandidateName nvarchar(128), @Suffix int;
		declare cDupIndexes cursor local static read_only forward_only for
			select	dup.IndexID, dup.TargetName
			from (
				select	IndexID, TargetName,
						row_number() over (partition by lower(TargetName) order by IsPrimaryKey desc, IsUniqueConstraint desc, IsUnique desc, IndexID) rn
				from #SourceIndexes
			) dup
			where dup.rn > 1
			order by dup.rn, dup.IndexID;
		open cDupIndexes;
		fetch next from cDupIndexes into @DupIndexID, @BaseName;
		while @@fetch_status = 0
		begin
			select @Suffix = 2;
			while 1 = 1
			begin
				select @CandidateName = left(@BaseName, 128 - len(N'_' + cast(@Suffix as nvarchar(10)))) + N'_' + cast(@Suffix as nvarchar(10));
				if not exists (select 1 from #SourceIndexes where IndexID <> @DupIndexID and lower(TargetName) = lower(@CandidateName))
					break;
				select @Suffix += 1;
			end;
			update #SourceIndexes
				set TargetName = @CandidateName
			where IndexID = @DupIndexID;
			fetch next from cDupIndexes into @DupIndexID, @BaseName;
		end;
		close cDupIndexes;
		deallocate cDupIndexes;
	end;

	create table #ScriptParts (Ordinal int not null, SubOrder int not null, ObjectName nvarchar(512), Definition nvarchar(max));

	insert into #ScriptParts (Ordinal, SubOrder, ObjectName, Definition)
		select top 1
				1, t.ColumnID, @TargetQuotedTableName,
				N'	if object_id(' + @TargetFullTableLiteral + N', N''U'') is null
		create table ' + @TargetQuotedTableName + N'
		(
			' + quotename(t.ColumnName)
				+ N' ' + case when t.IsTimestamp = 1 then N'rowversion' else t.DataType end
				+ case when t.CollationName is not null then N' collate ' + t.CollationName else N'' end
				+ case when t.IsNullable = 1 then N' null' else N' not null' end
				+ case when t.IsIdentity = 1 then N' identity(1,1)' else N'' end + N'
		);
'
		from #TableSchema t
		where t.IsComputed = 0
		order by t.ColumnID;

	insert into #ScriptParts (Ordinal, SubOrder, ObjectName, Definition)
		select	2, t.ColumnID, t.ColumnName,
				case
					when t.IsTimestamp = 1 then
						N'	if not exists (select 1 from sys.columns where object_id = object_id(' + @TargetFullTableLiteral + N') and name = N''' + replace(t.ColumnName, N'''', N'''''') + N''')
		exec(N''' + replace(N'alter table ' + @TargetQuotedTableName + N' add ' + quotename(t.ColumnName) + N' rowversion not null;', N'''', N'''''') + N''');
'
					else
						N'	if not exists (select 1 from sys.columns where object_id = object_id(' + @TargetFullTableLiteral + N') and name = N''' + replace(t.ColumnName, N'''', N'''''') + N''')
		exec(N''' + replace(
						N'alter table ' + @TargetQuotedTableName + N' add ' + quotename(t.ColumnName)
						+ N' ' + t.DataType
						+ case when t.CollationName is not null then N' collate ' + t.CollationName else N'' end
						+ case when t.IsNullable = 1 then N' null' else N' not null' end
						+ case when t.IsIdentity = 1 then N' identity(1,1)' else N'' end
						+ case when e.DefaultDefinition is not null then N' constraint ' + quotename(e.TargetDefaultName) + N' default ' + e.DefaultDefinition else N'' end
						+ N';',
						N'''', N''''''
					) + N''');
	else if exists (select 1 from sys.columns where object_id = object_id(' + @TargetFullTableLiteral + N') and name = N''' + replace(t.ColumnName, N'''', N'''''') + N''' and (isnull(type_name(system_type_id), type_name(user_type_id)) <> N''' + replace(e.BaseTypeName, N'''', N'''''') + N''' or max_length <> ' + cast(t.MaxLength as nvarchar(20)) + N' or precision <> ' + cast(e.Precision as nvarchar(20)) + N' or scale <> ' + cast(e.Scale as nvarchar(20)) + N' or is_nullable <> ' + cast(cast(t.IsNullable as int) as nvarchar(1)) + N' or isnull(collation_name, N'''') <> N''' + replace(isnull(t.CollationName, N''), N'''', N'''''') + N'''))
		exec(N''' + replace(
						N'alter table ' + @TargetQuotedTableName + N' alter column ' + quotename(t.ColumnName)
						+ N' ' + t.DataType
						+ case when t.CollationName is not null then N' collate ' + t.CollationName else N'' end
						+ case when t.IsNullable = 1 then N' null' else N' not null' end
						+ N';',
						N'''', N''''''
					) + N''');
'
				end
		from #TableSchema t
			inner join #SourceColumnExtra e on e.ColumnID = t.ColumnID
		where t.IsComputed = 0;

	insert into #ScriptParts (Ordinal, SubOrder, ObjectName, Definition)
		select	3, t.ColumnID, t.ColumnName,
				N'	if not exists (select 1 from sys.columns where object_id = object_id(' + @TargetFullTableLiteral + N') and name = N''' + replace(t.ColumnName, N'''', N'''''') + N''')
		exec(N''' + replace(
						N'alter table ' + @TargetQuotedTableName + N' add ' + quotename(t.ColumnName) + N' as ' + t.ComputedColumnDefinition
						+ case when t.IsNullable = 0 and t.ComputedColumnDefinition like N'% persisted' then N' not null' else N'' end + N';',
						N'''', N''''''
					) + N''');
'
		from #TableSchema t
		where t.IsComputed = 1;

	insert into #ScriptParts (Ordinal, SubOrder, ObjectName, Definition)
		select	case
					when i.IsPrimaryKey = 1 then 4
					when i.IsUniqueConstraint = 1 then 5
					when i.IsUnique = 1 then 6
					when i.TypeDesc like N'%COLUMNSTORE%' then 8
					else 7
				end,
				i.IndexID,
				i.TargetName,
				case
					when i.IsPrimaryKey = 1 then
						N'	if not exists (select 1 from sys.indexes where object_id = object_id(' + @TargetFullTableLiteral + N') and (name = N''' + replace(i.TargetName, N'''', N'''''') + N''' or is_primary_key = 1))
		exec(N''' + replace(
						N'alter table ' + @TargetQuotedTableName + N' add constraint ' + quotename(i.TargetName) + N' primary key ' + lower(i.TypeDesc) + N' (' + i.KeyCols + N')'
						+ N' with (pad_index = ' + case when i.IsPadded = 1 then N'on' else N'off' end
						+ case when i.IndexFillFactor > 0 then N', fillfactor = ' + cast(i.IndexFillFactor as nvarchar(3)) else N'' end
						+ case when i.IgnoreDupKey = 1 then N', ignore_dup_key = on' else N'' end
						+ isnull(N', data_compression = ' + i.CompressionDesc, N'') + N');',
						N'''', N''''''
					) + N''');
'
					when i.IsUniqueConstraint = 1 then
						N'	if not exists (select 1 from sys.indexes where object_id = object_id(' + @TargetFullTableLiteral + N') and name = N''' + replace(i.TargetName, N'''', N'''''') + N''')
		exec(N''' + replace(
						N'alter table ' + @TargetQuotedTableName + N' add constraint ' + quotename(i.TargetName) + N' unique ' + lower(i.TypeDesc) + N' (' + i.KeyCols + N')'
						+ N' with (pad_index = ' + case when i.IsPadded = 1 then N'on' else N'off' end
						+ case when i.IndexFillFactor > 0 then N', fillfactor = ' + cast(i.IndexFillFactor as nvarchar(3)) else N'' end
						+ case when i.IgnoreDupKey = 1 then N', ignore_dup_key = on' else N'' end
						+ isnull(N', data_compression = ' + i.CompressionDesc, N'') + N');',
						N'''', N''''''
					) + N''');
'
					when i.TypeDesc = N'CLUSTERED COLUMNSTORE' then
						N'	if not exists (select 1 from sys.indexes where object_id = object_id(' + @TargetFullTableLiteral + N') and name = N''' + replace(i.TargetName, N'''', N'''''') + N''')
		exec(N''' + replace(
						N'create clustered columnstore index ' + quotename(i.TargetName) + N' on ' + @TargetQuotedTableName
						+ case when i.CompressionDesc = N'columnstore_archive' then N' with (data_compression = columnstore_archive)' else N'' end + N';',
						N'''', N''''''
					) + N''');
'
					when i.TypeDesc like N'%COLUMNSTORE%' then
						N'	if not exists (select 1 from sys.indexes where object_id = object_id(' + @TargetFullTableLiteral + N') and name = N''' + replace(i.TargetName, N'''', N'''''') + N''')
		exec(N''' + replace(
						N'create ' + lower(i.TypeDesc) + N' index ' + quotename(i.TargetName) + N' on ' + @TargetQuotedTableName
						+ isnull(N' (' + i.IncludeCols + N')', N'')
						+ isnull(N' where ' + i.FilterDefinition, N'')
						+ case when i.CompressionDesc = N'columnstore_archive' then N' with (data_compression = columnstore_archive)' else N'' end + N';',
						N'''', N''''''
					) + N''');
'
					else
						N'	if not exists (select 1 from sys.indexes where object_id = object_id(' + @TargetFullTableLiteral + N') and name = N''' + replace(i.TargetName, N'''', N'''''') + N''')
		exec(N''' + replace(
						N'create ' + case when i.IsUnique = 1 then N'unique ' else N'' end + lower(i.TypeDesc)
						+ N' index ' + quotename(i.TargetName) + N' on ' + @TargetQuotedTableName + N' (' + i.KeyCols + N')'
						+ isnull(N' include (' + i.IncludeCols + N')', N'')
						+ isnull(N' where ' + i.FilterDefinition, N'')
						+ N' with (pad_index = ' + case when i.IsPadded = 1 then N'on' else N'off' end
						+ case when i.IndexFillFactor > 0 then N', fillfactor = ' + cast(i.IndexFillFactor as nvarchar(3)) else N'' end
						+ case when i.IgnoreDupKey = 1 then N', ignore_dup_key = on' else N'' end
						+ isnull(N', data_compression = ' + i.CompressionDesc, N'') + N');',
						N'''', N''''''
					) + N''');
'
				end
		from #SourceIndexes i;

	insert into #ScriptParts (Ordinal, SubOrder, ObjectName, Definition)
		select	9, e.ColumnID, e.TargetDefaultName,
				N'	if not exists (select 1 from sys.default_constraints where parent_object_id = object_id(' + @TargetFullTableLiteral + N') and parent_column_id = columnproperty(object_id(' + @TargetFullTableLiteral + N'), N''' + replace(t.ColumnName, N'''', N'''''') + N''', ''ColumnId''))
		exec(N''' + replace(
						N'alter table ' + @TargetQuotedTableName + N' add constraint ' + quotename(e.TargetDefaultName) + N' default ' + e.DefaultDefinition + N' for ' + quotename(t.ColumnName) + N';',
						N'''', N''''''
					) + N''');
'
		from #SourceColumnExtra e
			inner join #TableSchema t on t.ColumnID = e.ColumnID
		where e.DefaultDefinition is not null;

	select @CreateTable = N'begin try
	begin transaction;
' + (
		select Definition
		from #ScriptParts
		order by Ordinal, SubOrder, ObjectName
		for xml path(''), type
	).value('.', 'nvarchar(max)') + N'	commit;
end try
begin catch
	if @@trancount > 0
		rollback;
	throw;
end catch;';

	declare	@PhysicalPkJoin nvarchar(max) = null,
			@AltKeyNullCheck nvarchar(max) = null,
			@DeleteBlock nvarchar(max) = N'';

	declare @PhysicalPkCols table (ColumnID int not null primary key);
	insert into @PhysicalPkCols (ColumnID)
		select ColumnID from #TableSchema where PrimaryKeyOrder > 0;

	if @AlternatePrimaryKey is not null
	begin
		select @PhysicalPkJoin = stuff((
			select N' and '
				+ case when @UseVarcharDateTime = 1 and (DataType like 'datetime%' or DataType like 'time%') and DataType not in ('timestamp', 'rowversion')
					then N'convert(' + DataType + N', s.' + quotename(ColumnName) + N', 121)'
					else N's.' + quotename(ColumnName)
				end
				+ N' = t.' + quotename(ColumnName)
			from #TableSchema
			where PrimaryKeyOrder > 0
			order by PrimaryKeyOrder
			for xml path(''), type
		).value('.', 'nvarchar(max)'), 1, 5, N'');

		update #TableSchema set PrimaryKeyOrder = 0;

		declare @AltKeys table (KeyOrder int identity(1, 1) not null, ColumnName nvarchar(128) not null);
		insert into @AltKeys (ColumnName)
			select isnull(parsename(trim(a.value), 1), trim(a.value))
			from string_split(@AlternatePrimaryKey, ',') a
			where trim(a.value) <> '';
		if not exists (select 1 from @AltKeys)
			throw 50000, 'Alternate primary key is incorrect.', 1;
		if exists (
			select 1
			from @AltKeys k
				left join #TableSchema t on t.ColumnName collate database_default = k.ColumnName collate database_default
			where t.ColumnName is null
		)
			throw 50000, 'Alternate primary key contains an unknown column.', 1;
		if exists (
			select 1
			from @AltKeys
			group by lower(ColumnName)
			having count(*) > 1
		)
			throw 50000, 'Alternate primary key contains a duplicate column.', 1;

		update t
			set t.PrimaryKeyOrder = k.KeyOrder
		from #TableSchema t
			inner join @AltKeys k on t.ColumnName collate database_default = k.ColumnName collate database_default;
	end;
	if not exists (select 1 from #TableSchema where PrimaryKeyOrder > 0)
		throw 50000, 'Target table requires a primary key or @AlternatePrimaryKey.', 1;

	select @CreateInterface = N'create or alter view ' + @InterfaceName + N' as select top 0 '
		+ (
			select N'cast(null as '
				+ case when @UseVarcharDateTime = 1 and (DataType like 'datetime%' or DataType like 'time%') and DataType not in ('timestamp', 'rowversion') then N'varchar(100)' else DataType end
				+ N')'
				+ case when CollationName is not null and not (@UseVarcharDateTime = 1 and (DataType like 'datetime%' or DataType like 'time%') and DataType not in ('timestamp', 'rowversion')) then N' collate ' + CollationName else N'' end
				+ N' as ' + quotename(ColumnName) + N','
			from #TableSchema
			order by ColumnID
			for xml path(''), type
		).value('.', 'nvarchar(max)') + N'cast(0 as bit) as __$IsDeleted;';

	declare	@HasIdentity bit = iif(exists (select 1 from #TableSchema where IsIdentity = 1), 1, 0),
			@IdentityOn nvarchar(512) = isnull((select top 1 N'set identity_insert ' + @TargetQuotedTableName + N' on;' from #TableSchema where IsIdentity = 1), N''),
			@IdentityOff nvarchar(512) = isnull((select top 1 N'set identity_insert ' + @TargetQuotedTableName + N' off;' from #TableSchema where IsIdentity = 1), N''),
			@StrictJoinClause nvarchar(max) = stuff((
				select N' and '
					+ case when @UseVarcharDateTime = 1 and (DataType like 'datetime%' or DataType like 'time%') and DataType not in ('timestamp', 'rowversion')
						then N'convert(' + DataType + N', s.' + quotename(ColumnName) + N', 121)'
						else N's.' + quotename(ColumnName)
					end
					+ N' = t.' + quotename(ColumnName)
				from #TableSchema
				where PrimaryKeyOrder > 0
				order by PrimaryKeyOrder
				for xml path(''), type
			).value('.', 'nvarchar(max)'), 1, 5, N''),
			@JoinClause nvarchar(max) = stuff((
				select N' and '
					+ case
						when IsNullable = 1 then
							N'(('
							+ case when @UseVarcharDateTime = 1 and (DataType like 'datetime%' or DataType like 'time%') and DataType not in ('timestamp', 'rowversion')
								then N'convert(' + DataType + N', s.' + quotename(ColumnName) + N', 121)'
								else N's.' + quotename(ColumnName)
							end
							+ N' = t.' + quotename(ColumnName) + N') or (s.' + quotename(ColumnName) + N' is null and t.' + quotename(ColumnName) + N' is null))'
						else
							case when @UseVarcharDateTime = 1 and (DataType like 'datetime%' or DataType like 'time%') and DataType not in ('timestamp', 'rowversion')
								then N'convert(' + DataType + N', s.' + quotename(ColumnName) + N', 121)'
								else N's.' + quotename(ColumnName)
							end
							+ N' = t.' + quotename(ColumnName)
					end
				from #TableSchema
				where PrimaryKeyOrder > 0
				order by PrimaryKeyOrder
				for xml path(''), type
			).value('.', 'nvarchar(max)'), 1, 5, N''),
			@InsertCols nvarchar(max) = stuff((
				select N',' + quotename(ColumnName)
				from #TableSchema
				where IsComputed <> 1 and IsTimestamp <> 1
				order by ColumnID
				for xml path(''), type
			).value('.', 'nvarchar(max)'), 1, 1, N''),
			@InsertVals nvarchar(max) = stuff((
				select N','
					+ case when @UseVarcharDateTime = 1 and (DataType like 'datetime%' or DataType like 'time%') and DataType not in ('timestamp', 'rowversion')
						then N'convert(' + DataType + N', s.' + quotename(ColumnName) + N', 121)'
						else N's.' + quotename(ColumnName)
					end
				from #TableSchema
				where IsComputed <> 1 and IsTimestamp <> 1
				order by ColumnID
				for xml path(''), type
			).value('.', 'nvarchar(max)'), 1, 1, N'');

	if @PhysicalPkJoin is not null and @PhysicalPkJoin <> @StrictJoinClause
	begin
		select @AltKeyNullCheck = stuff((
			select N' or s.' + quotename(ColumnName) + N' is null'
			from #TableSchema
			where PrimaryKeyOrder > 0
			order by PrimaryKeyOrder
			for xml path(''), type
		).value('.', 'nvarchar(max)'), 1, 4, N'');

		select @DeleteBlock = N'
	if exists (select 1 from inserted where isnull(__$IsDeleted, 0) = 1)
	begin
		delete t
		from ' + @TargetQuotedTableName + N' t
			inner join inserted s on ' + @StrictJoinClause + N'
		where isnull(s.__$IsDeleted, 0) = 1;

		delete t
		from ' + @TargetQuotedTableName + N' t
			inner join inserted s on ' + @PhysicalPkJoin + N'
		where isnull(s.__$IsDeleted, 0) = 1
			and (' + @AltKeyNullCheck + N');
	end;';
	end;

	declare	@InitFlagBlock nvarchar(max) = N'
	/*
	-- Uncomment to check whether this batch is part of initialization (0) or delta sync (1).
	declare @IsInitializationCompleted bit = isnull(try_cast(session_context(N''z.Sync.IsInitializationCompleted'') as bit), 1);
	*/',
			@UniqueConflictPkClause nvarchar(max) = stuff((
				select N' and '
					+ case
						when IsNullable = 1 then
							N'((s.' + quotename(ColumnName) + N' is not null and t.' + quotename(ColumnName) + N' is not null and '
							+ case when @UseVarcharDateTime = 1 and (DataType like 'datetime%' or DataType like 'time%') and DataType not in ('timestamp', 'rowversion')
								then N'convert(' + DataType + N', s.' + quotename(ColumnName) + N', 121)'
								else N's.' + quotename(ColumnName)
							end
							+ N' = t.' + quotename(ColumnName) + N') or (s.' + quotename(ColumnName) + N' is null and t.' + quotename(ColumnName) + N' is null))'
						else
							case when @UseVarcharDateTime = 1 and (DataType like 'datetime%' or DataType like 'time%') and DataType not in ('timestamp', 'rowversion')
								then N'convert(' + DataType + N', s.' + quotename(ColumnName) + N', 121)'
								else N's.' + quotename(ColumnName)
							end
							+ N' = t.' + quotename(ColumnName)
					end
				from #TableSchema
				where PrimaryKeyOrder > 0
				order by PrimaryKeyOrder
				for xml path(''), type
			).value('.', 'nvarchar(max)'), 1, 5, N''),
			@UniqueConflictDeletes nvarchar(max),
			@UniqueConflictBlock nvarchar(max) = N'';

	select @UniqueConflictDeletes = (
		select N'
	-- ' + replace(i.TargetName, N'*/', N'* /') + N'
	delete t
	from inserted s
		inner loop join ' + @TargetQuotedTableName + N' t on ' + u.UkJoinClause + N' and not (' + @UniqueConflictPkClause + N')
	where isnull(s.__$IsDeleted, 0) = 0;'
		from #SourceIndexes i
			cross apply (
				select stuff((
					select N' and '
						+ case
							when t.IsNullable = 1 then
								N'(('
								+ case when @UseVarcharDateTime = 1 and (t.DataType like 'datetime%' or t.DataType like 'time%') and t.DataType not in ('timestamp', 'rowversion')
									then N'convert(' + t.DataType + N', s.' + quotename(t.ColumnName) + N', 121)'
									else N's.' + quotename(t.ColumnName)
								end
								+ N' = t.' + quotename(t.ColumnName) + N') or (s.' + quotename(t.ColumnName) + N' is null and t.' + quotename(t.ColumnName) + N' is null))'
							else
								case when @UseVarcharDateTime = 1 and (t.DataType like 'datetime%' or t.DataType like 'time%') and t.DataType not in ('timestamp', 'rowversion')
									then N'convert(' + t.DataType + N', s.' + quotename(t.ColumnName) + N', 121)'
									else N's.' + quotename(t.ColumnName)
								end
								+ N' = t.' + quotename(t.ColumnName)
						end
					from #SourceUniqueIndexColumns uc
						inner join #TableSchema t on t.ColumnID = uc.ColumnID
					where uc.IndexID = i.IndexID
					order by uc.KeyOrdinal
					for xml path(''), type
				).value('.', 'nvarchar(max)'), 1, 5, N'') UkJoinClause
			) u
		where i.IsUnique = 1
			and i.FilterDefinition is null
			and i.TypeDesc not like N'%COLUMNSTORE%'
			and u.UkJoinClause is not null
			and not exists (
								select	1
								from #SourceUniqueIndexColumns uc
									inner join #TableSchema t on t.ColumnID = uc.ColumnID
								where uc.IndexID = i.IndexID
									and (
											t.IsTimestamp = 1
											or (
													t.IsComputed = 1
													and t.PrimaryKeyOrder = 0
													and not exists (select 1 from @PhysicalPkCols p where p.ColumnID = t.ColumnID)
											   )
										)
						   )
			and exists (
							select	1
							from #TableSchema pk
							where pk.PrimaryKeyOrder > 0
								and not exists (
													select	1
													from #SourceUniqueIndexColumns uc
													where uc.IndexID = i.IndexID
														and uc.ColumnID = pk.ColumnID
											   )
					   )
		order by i.IsPrimaryKey desc, i.IsUniqueConstraint desc, i.IndexID
		for xml path(''), type
	).value('.', 'nvarchar(max)');

	if nullif(@UniqueConflictDeletes, N'') is not null
		select @UniqueConflictBlock = N'
	/*
	-- Uncomment to remove target rows holding a conflicting unique key on a different primary key before merge.
	-- Review target foreign keys, triggers, and source isolation level before enabling.' + replace(@UniqueConflictDeletes, N'*/', N'* /') + N'
	*/';

	declare	@MergeBody nvarchar(max);
	if exists (select 1 from #TableSchema where ReadOnly = 0 and PrimaryKeyOrder = 0)
	begin
		declare	@DiffClause nvarchar(max) = stuff((
					select N' or s.' + quotename(ColumnName) + N' is null and t.' + quotename(ColumnName) + N' is not null or s.' + quotename(ColumnName) + N' is not null and t.' + quotename(ColumnName) + N' is null or '
						+ case
							when DataType in ('xml', 'geometry', 'geography') then N'cast(s.' + quotename(ColumnName) + N' as varbinary(max)) <> cast(t.' + quotename(ColumnName) + N' as varbinary(max))'
							when SystemType = 'image' then N'datalength(s.' + quotename(ColumnName) + N') <> datalength(t.' + quotename(ColumnName) + N') or cast(s.' + quotename(ColumnName) + N' as varbinary(max)) <> cast(t.' + quotename(ColumnName) + N' as varbinary(max))'
							when SystemType = 'text' then N'datalength(s.' + quotename(ColumnName) + N') <> datalength(t.' + quotename(ColumnName) + N') or cast(cast(s.' + quotename(ColumnName) + N' as varchar(max)) as varbinary(max)) <> cast(cast(t.' + quotename(ColumnName) + N' as varchar(max)) as varbinary(max))'
							when SystemType = 'ntext' then N'datalength(s.' + quotename(ColumnName) + N') <> datalength(t.' + quotename(ColumnName) + N') or cast(cast(s.' + quotename(ColumnName) + N' as nvarchar(max)) as varbinary(max)) <> cast(cast(t.' + quotename(ColumnName) + N' as nvarchar(max)) as varbinary(max))'
							when SystemType in ('varchar', 'nvarchar') then N'datalength(s.' + quotename(ColumnName) + N') <> datalength(t.' + quotename(ColumnName) + N') or cast(s.' + quotename(ColumnName) + N' as varbinary(' + iif(MaxLength = -1, N'max', N'8000') + N')) <> cast(t.' + quotename(ColumnName) + N' as varbinary(' + iif(MaxLength = -1, N'max', N'8000') + N'))'
							when SystemType in ('char', 'nchar') and isnull(CollationName, N'') not like N'%[_]BIN%' then N'cast(s.' + quotename(ColumnName) + N' as varbinary(8000)) <> cast(t.' + quotename(ColumnName) + N' as varbinary(8000))'
							when SystemType = 'varbinary' then N'datalength(s.' + quotename(ColumnName) + N') <> datalength(t.' + quotename(ColumnName) + N') or s.' + quotename(ColumnName) + N' <> t.' + quotename(ColumnName)
							when SystemType = 'datetimeoffset' and @UseVarcharDateTime = 1 then N'convert(' + DataType + N', s.' + quotename(ColumnName) + N', 121) <> t.' + quotename(ColumnName) + N' or datepart(tzoffset, convert(' + DataType + N', s.' + quotename(ColumnName) + N', 121)) <> datepart(tzoffset, t.' + quotename(ColumnName) + N')'
							when SystemType = 'datetimeoffset' then N's.' + quotename(ColumnName) + N' <> t.' + quotename(ColumnName) + N' or datepart(tzoffset, s.' + quotename(ColumnName) + N') <> datepart(tzoffset, t.' + quotename(ColumnName) + N')'
							when @UseVarcharDateTime = 1 and (DataType like 'datetime%' or DataType like 'time%') and DataType not in ('timestamp', 'rowversion') then N'convert(' + DataType + N', s.' + quotename(ColumnName) + N', 121) <> t.' + quotename(ColumnName)
							else N's.' + quotename(ColumnName) + N' <> t.' + quotename(ColumnName)
						end
					from #TableSchema
					where ReadOnly = 0 and PrimaryKeyOrder = 0
					order by ColumnID
					for xml path(''), type
				).value('.', 'nvarchar(max)'), 1, 4, N''),
				@UpdateClause nvarchar(max) = stuff((
					select N', t.' + quotename(ColumnName) + N' = '
						+ case when @UseVarcharDateTime = 1 and (DataType like 'datetime%' or DataType like 'time%') and DataType not in ('timestamp', 'rowversion')
							then N'convert(' + DataType + N', s.' + quotename(ColumnName) + N', 121)'
							else N's.' + quotename(ColumnName)
						end
					from #TableSchema
					where ReadOnly = 0 and PrimaryKeyOrder = 0
					order by ColumnID
					for xml path(''), type
				).value('.', 'nvarchar(max)'), 1, 2, N'');

		if @DeleteBlock = N''
			select @MergeBody = N'	merge ' + @TargetQuotedTableName + N' t
	using inserted s on ' + @JoinClause + N'
	when not matched and isnull(s.__$IsDeleted, 0) = 0 then
		insert (' + @InsertCols + N')
			values (' + @InsertVals + N')
	when matched and isnull(s.__$IsDeleted, 0) = 0 and (' + @DiffClause + N') then
		update set ' + @UpdateClause + N'
	when matched and isnull(s.__$IsDeleted, 0) = 1 then
		delete;';
		else
			select @MergeBody = N'	merge ' + @TargetQuotedTableName + N' t
	using (select * from inserted where isnull(__$IsDeleted, 0) = 0) s on ' + @JoinClause + N'
	when not matched then
		insert (' + @InsertCols + N')
			values (' + @InsertVals + N')
	when matched and (' + @DiffClause + N') then
		update set ' + @UpdateClause + N';';
	end
	else
	begin
		if @DeleteBlock = N''
			select @MergeBody = N'	merge ' + @TargetQuotedTableName + N' t
	using inserted s on ' + @JoinClause + N'
	when not matched and isnull(s.__$IsDeleted, 0) = 0 then
		insert (' + @InsertCols + N')
			values (' + @InsertVals + N')
	when matched and isnull(s.__$IsDeleted, 0) = 1 then
		delete;';
		else
			select @MergeBody = N'	merge ' + @TargetQuotedTableName + N' t
	using (select * from inserted where isnull(__$IsDeleted, 0) = 0) s on ' + @JoinClause + N'
	when not matched then
		insert (' + @InsertCols + N')
			values (' + @InsertVals + N');';
	end;

	if @HasIdentity = 1
		select @CreateTrigger = N'create or alter trigger ' + @TriggerName + N' on ' + @InterfaceName + N'
instead of insert
as
begin
	if @@rowcount = 0
		return;
	set nocount on;' + @InitFlagBlock + @DeleteBlock + @UniqueConflictBlock + N'
	begin try
		' + @IdentityOn + N'
' + @MergeBody + N'
		' + @IdentityOff + N'
	end try
	begin catch
		' + @IdentityOff + N'
		throw;
	end catch;
end';
	else
		select @CreateTrigger = N'create or alter trigger ' + @TriggerName + N' on ' + @InterfaceName + N'
instead of insert
as
begin
	if @@rowcount = 0
		return;
	set nocount on;' + @InitFlagBlock + @DeleteBlock + @UniqueConflictBlock + N'
' + @MergeBody + N'
end';
end
go
