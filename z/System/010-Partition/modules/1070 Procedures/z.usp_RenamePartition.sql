/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/010-Partition/modules/1070%20Procedures/z.usp_RenamePartition.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/010-Partition/docs/reference/rename.md#zusp_renamepartition

Atomically renames a partition function and/or its single partition scheme in a
caller-initiated transaction using metadata-only partition switching (1-hop when target
names do not collide with source names, 2-hop via temporary partition objects otherwise),
preserving all aligned tables, indexes, per-partition compression, constraints, foreign
keys, ownership, permissions, DML triggers, and identity continuity.
*/
create or alter procedure z.usp_RenamePartition
(
	@PartitionFunctionName nvarchar(max) = null,
	@NewPartitionFunctionName nvarchar(max) = null,
	@PartitionSchemeName nvarchar(max) = null,
	@NewPartitionSchemeName nvarchar(max) = null,
	@WithCheck bit = 1,
	@ShowPlan bit = 0,
	@DatabaseName nvarchar(max) = null
)
as
begin
	set nocount on;
	declare	@IsShowPlan bit = isnull(@ShowPlan, 0);
	if @IsShowPlan = 0 and @@trancount = 0
		throw 50000, 'z.usp_RenamePartition must be executed within an active transaction.', 1;

	create table #RenameNames (Role varchar(10) not null primary key, RawName nvarchar(max), ParsedName nvarchar(128), IsInvalid bit not null default (0));
	insert into #RenameNames (Role, RawName)
		values	('OldPF', @PartitionFunctionName),
				('NewPF', @NewPartitionFunctionName),
				('OldPS', @PartitionSchemeName),
				('NewPS', @NewPartitionSchemeName);

	update n
		set ParsedName = case
							when n.RawName is null then null
							when nullif(trim(n.RawName), N'') is null then null
							when u.UnquotedName is not null and nullif(trim(u.UnquotedName), N'') is not null and datalength(u.UnquotedName) <= 256 then u.UnquotedName
						end,
			IsInvalid = case
							when n.RawName is null then 0
							when nullif(trim(n.RawName), N'') is null then 1
							when u.UnquotedName is null or nullif(trim(u.UnquotedName), N'') is null or datalength(u.UnquotedName) > 256 then 1
							else 0
						end
	from #RenameNames n
		cross apply (
						select	iif(
									left(n.RawName, 1) = N'[' and right(n.RawName, 1) = N']' and datalength(n.RawName) >= 6,
									substring(n.RawName, 2, (datalength(n.RawName) / 2) - 2),
									null
								) InnerName
					) b
		cross apply (
						select	case
									when left(n.RawName, 1) = N'[' and right(n.RawName, 1) = N']' then
										case
											when b.InnerName is not null and charindex(N']', replace(b.InnerName, N']]', N'')) = 0
											then replace(b.InnerName, N']]', N']')
										end
									when charindex(N'.', n.RawName) = 0 and charindex(N'[', n.RawName) = 0 and charindex(N']', n.RawName) = 0 then n.RawName
								end UnquotedName
					) u;

	if exists (select 1 from #RenameNames where IsInvalid = 1)
		throw 50000, 'Partition function and partition scheme names must be valid unqualified identifiers (max 128 characters).', 1;

	declare	@ParsedOldPF nvarchar(128), @ParsedNewPF nvarchar(128),
			@ParsedOldPS nvarchar(128), @ParsedNewPS nvarchar(128);
	select	@ParsedOldPF = max(case when Role = 'OldPF' then ParsedName end),
			@ParsedNewPF = max(case when Role = 'NewPF' then ParsedName end),
			@ParsedOldPS = max(case when Role = 'OldPS' then ParsedName end),
			@ParsedNewPS = max(case when Role = 'NewPS' then ParsedName end)
	from #RenameNames;

	if @ParsedOldPF is null and @ParsedOldPS is null
		throw 50000, 'At least one of @PartitionFunctionName or @PartitionSchemeName must be specified.', 1;
	if @ParsedNewPF is null and @ParsedNewPS is null
		throw 50000, 'At least one of @NewPartitionFunctionName or @NewPartitionSchemeName must be specified.', 1;

	declare	@TargetDatabase sysname, @UnquotedDatabaseName nvarchar(max);
	if @DatabaseName is null
		select	@TargetDatabase = db_name();
	else
	begin
		if datalength(@DatabaseName) >= 6
			and left(@DatabaseName, 1) = N'['
			and right(@DatabaseName, 1) = N']'
		begin
			declare	@InnerDatabaseName nvarchar(max) = substring(@DatabaseName, 2, (datalength(@DatabaseName) / 2) - 2);
			if charindex(N']', replace(@InnerDatabaseName, N']]', N'')) = 0
				select	@UnquotedDatabaseName = replace(@InnerDatabaseName, N']]', N']');
		end;

		if @UnquotedDatabaseName is not null and datalength(@UnquotedDatabaseName) <= 256
			select	@TargetDatabase = d.name
			from sys.databases d
			where d.name = @UnquotedDatabaseName
				and datalength(d.name) = datalength(@UnquotedDatabaseName)
				and d.state = 0
				and has_dbaccess(d.name) = 1;

		if @TargetDatabase is null and datalength(@DatabaseName) <= 256
			select	@TargetDatabase = d.name
			from sys.databases d
			where d.name = @DatabaseName
				and datalength(d.name) = datalength(@DatabaseName)
				and d.state = 0
				and has_dbaccess(d.name) = 1;

		if @TargetDatabase is null
			throw 50000, '@DatabaseName must identify an existing online accessible database.', 1;
	end;

	declare	@DatabaseExecutor nvarchar(300) = quotename(@TargetDatabase) + N'.sys.sp_executesql';

	if @IsShowPlan = 0
	begin
		declare	@RenameLockResult int;
		exec @DatabaseExecutor	N'exec @RenameLockResult = sys.sp_getapplock @Resource = N''z.usp_RenamePartition'', @LockMode = ''Exclusive'', @LockOwner = ''Transaction'', @LockTimeout = 0;',
								N'@RenameLockResult int output',
								@RenameLockResult = @RenameLockResult output;
		if isnull(@RenameLockResult, -999) < 0
			throw 50000, 'Another partition rename execution is already active in the target database.', 1;
	end;

	declare	@OldFunctionID int, @OldPFName nvarchar(128), @OldFanout int, @OldBoundaryOnRight bit,
			@OldSchemeID int, @OldPSName nvarchar(128), @SchemeFunctionID int, @SchemeCount int;

	declare	@ResolvePartitionSQL nvarchar(max) = N'
if @ParsedOldPF is not null
	select	@OldFunctionID = pf.function_id,
			@OldPFName = pf.name,
			@OldFanout = pf.fanout,
			@OldBoundaryOnRight = pf.boundary_value_on_right
	from sys.partition_functions pf
	where pf.name = @ParsedOldPF;

if @ParsedOldPS is not null
	select	@OldSchemeID = ps.data_space_id,
			@OldPSName = ps.name,
			@SchemeFunctionID = ps.function_id
	from sys.partition_schemes ps
	where ps.name = @ParsedOldPS;

if @ParsedOldPF is null and @OldFunctionID is null and @SchemeFunctionID is not null
	select	@OldFunctionID = pf.function_id,
			@OldPFName = pf.name,
			@OldFanout = pf.fanout,
			@OldBoundaryOnRight = pf.boundary_value_on_right
	from sys.partition_functions pf
	where pf.function_id = @SchemeFunctionID;

if @OldFunctionID is not null
begin
	select	@SchemeCount = count(*)
	from sys.partition_schemes
	where function_id = @OldFunctionID;

	if @ParsedOldPS is null and @SchemeCount = 1 and @OldSchemeID is null
		select	@OldSchemeID = ps.data_space_id,
				@OldPSName = ps.name,
				@SchemeFunctionID = ps.function_id
		from sys.partition_schemes ps
		where ps.function_id = @OldFunctionID;
end;';

	exec @DatabaseExecutor	@ResolvePartitionSQL,
							N'@ParsedOldPF nvarchar(128), @ParsedOldPS nvarchar(128), @OldFunctionID int output, @OldPFName nvarchar(128) output, @OldFanout int output, @OldBoundaryOnRight bit output, @OldSchemeID int output, @OldPSName nvarchar(128) output, @SchemeFunctionID int output, @SchemeCount int output',
							@ParsedOldPF = @ParsedOldPF, @ParsedOldPS = @ParsedOldPS,
							@OldFunctionID = @OldFunctionID output, @OldPFName = @OldPFName output,
							@OldFanout = @OldFanout output, @OldBoundaryOnRight = @OldBoundaryOnRight output,
							@OldSchemeID = @OldSchemeID output, @OldPSName = @OldPSName output,
							@SchemeFunctionID = @SchemeFunctionID output, @SchemeCount = @SchemeCount output;

	if @ParsedOldPF is not null and @OldFunctionID is null
		throw 50000, '@PartitionFunctionName does not exist in the target database.', 1;
	if @ParsedOldPS is not null and @OldSchemeID is null
		throw 50000, '@PartitionSchemeName does not exist in the target database.', 1;
	if @ParsedOldPF is not null and @ParsedOldPS is not null and @SchemeFunctionID <> @OldFunctionID
		throw 50000, '@PartitionSchemeName does not belong to @PartitionFunctionName.', 1;
	if @SchemeCount > 1
		throw 50000, 'Partition functions with multiple partition schemes are not supported.', 1;
	if @OldSchemeID is null and @ParsedNewPS is not null
		throw 50000, 'Partition function has no partition scheme to rename.', 1;

	declare	@EffectiveNewPF nvarchar(128) = isnull(@ParsedNewPF, @OldPFName),
			@EffectiveNewPS nvarchar(128) = case when @OldSchemeID is not null then isnull(@ParsedNewPS, @OldPSName) end;
	declare	@PFChanged bit = iif(@EffectiveNewPF collate Latin1_General_100_BIN2 <> @OldPFName collate Latin1_General_100_BIN2, 1, 0),
			@PSChanged bit = iif(@OldSchemeID is not null and @EffectiveNewPS collate Latin1_General_100_BIN2 <> @OldPSName collate Latin1_General_100_BIN2, 1, 0);

	create table #RenameScript (Ordinal int identity(1, 1) not null primary key, PartName varchar(40) not null, Definition nvarchar(max) not null);

	if @PFChanged = 0 and @PSChanged = 0
	begin
		if @IsShowPlan = 1
			select	Ordinal, PartName, Definition
			from #RenameScript
			order by Ordinal;
		return;
	end;

	declare	@PFExistsOther bit, @PSExistsOther bit, @PFCollidesSelf bit, @PSCollidesSelf bit,
			@PFParamType nvarchar(300), @PFBoundaryList nvarchar(max), @PSFileGroupList nvarchar(max),
			@UnsupportedParamType bit = 0;

	declare	@SpecSQL nvarchar(max) = N'
select	@PFExistsOther = iif(exists (select 1 from sys.partition_functions where name = @EffectiveNewPF and function_id <> @OldFunctionID), 1, 0),
		@PSExistsOther = iif(@OldSchemeID is not null and exists (select 1 from sys.partition_schemes where name = @EffectiveNewPS and data_space_id <> @OldSchemeID), 1, 0),
		@PFCollidesSelf = iif(@PFChanged = 1 and exists (select 1 from sys.partition_functions where name = @EffectiveNewPF and function_id = @OldFunctionID), 1, 0),
		@PSCollidesSelf = iif(@OldSchemeID is not null and exists (select 1 from sys.partition_schemes where name = @EffectiveNewPS and data_space_id = @OldSchemeID), 1, 0);

select	@PFParamType = case
							when t.is_user_defined = 1 then quotename(schema_name(t.schema_id)) + N''.'' + quotename(t.name)
							else t.name
								+ case
									when t.name in (N''varchar'', N''char'', N''varbinary'', N''binary'') then N''('' + convert(nvarchar(10), pp.max_length) + N'')''
									when t.name in (N''nvarchar'', N''nchar'') then N''('' + convert(nvarchar(10), pp.max_length / 2) + N'')''
									when t.name in (N''decimal'', N''numeric'') then N''('' + convert(nvarchar(10), pp.precision) + N'','' + convert(nvarchar(10), pp.scale) + N'')''
									when t.name in (N''datetime2'', N''datetimeoffset'', N''time'') then N''('' + convert(nvarchar(10), pp.scale) + N'')''
									when t.name = N''float'' then N''('' + convert(nvarchar(10), pp.precision) + N'')''
									else N''''
								end
						end,
		@UnsupportedParamType = iif(pp.system_type_id not in (36, 40, 41, 42, 43, 48, 52, 56, 58, 59, 60, 61, 62, 104, 106, 108, 122, 127, 165, 167, 173, 175, 231, 239), 1, 0)
from sys.partition_parameters pp
	inner join sys.types t on t.user_type_id = pp.user_type_id
where pp.function_id = @OldFunctionID
	and pp.parameter_id = 1;

select	@PFBoundaryList = string_agg(
										cast(
												case
													when r.value is null then N''cast(null as '' + @PFParamType + N'')''
													else
														case pp.system_type_id
															when 48 then convert(nvarchar(40), r.value)
															when 52 then convert(nvarchar(40), r.value)
															when 56 then convert(nvarchar(40), r.value)
															when 127 then convert(nvarchar(40), r.value)
															when 104 then convert(nvarchar(40), r.value)
															when 106 then convert(nvarchar(60), r.value)
															when 108 then convert(nvarchar(60), r.value)
															when 60 then convert(nvarchar(60), convert(money, r.value), 2)
															when 122 then convert(nvarchar(60), convert(smallmoney, r.value), 2)
															when 62 then convert(nvarchar(60), convert(float, r.value), 3)
															when 59 then convert(nvarchar(60), convert(real, r.value), 3)
															when 40 then N''convert(date, '''''' + convert(nvarchar(30), convert(date, r.value), 23) + N'''''', 23)''
															when 58 then N''convert(smalldatetime, '''''' + convert(nvarchar(30), convert(smalldatetime, r.value), 126) + N'''''', 126)''
															when 61 then N''convert(datetime, '''''' + convert(nvarchar(30), convert(datetime, r.value), 126) + N'''''', 126)''
															when 42 then N''convert(datetime2('' + convert(nvarchar(10), pp.scale) + N''), '''''' + convert(nvarchar(40), convert(datetime2(7), r.value), 126) + N'''''', 126)''
															when 41 then N''convert(time('' + convert(nvarchar(10), pp.scale) + N''), '''''' + convert(nvarchar(40), convert(time(7), r.value), 121) + N'''''', 121)''
															when 43 then N''convert(datetimeoffset('' + convert(nvarchar(10), pp.scale) + N''), '''''' + convert(nvarchar(50), convert(datetimeoffset(7), r.value), 126) + N'''''', 126)''
															when 36 then N''convert(uniqueidentifier, '''''' + convert(nvarchar(40), convert(uniqueidentifier, r.value)) + N'''''')''
															when 175 then N'''''''' + replace(convert(nvarchar(max), r.value), N'''''''', N'''''''''''') + N''''''''
															when 167 then N'''''''' + replace(convert(nvarchar(max), r.value), N'''''''', N'''''''''''') + N''''''''
															when 239 then N''N'''''' + replace(convert(nvarchar(max), r.value), N'''''''', N'''''''''''') + N''''''''
															when 231 then N''N'''''' + replace(convert(nvarchar(max), r.value), N'''''''', N'''''''''''') + N''''''''
															when 173 then convert(nvarchar(max), convert(varbinary(max), r.value), 1)
															when 165 then convert(nvarchar(max), convert(varbinary(max), r.value), 1)
														end
												end as nvarchar(max)
											),
										N'', ''
									) within group (order by r.boundary_id)
from sys.partition_range_values r
	inner join sys.partition_parameters pp on pp.function_id = r.function_id and pp.parameter_id = 1
where r.function_id = @OldFunctionID;

if @OldSchemeID is not null
	select	@PSFileGroupList = string_agg(cast(quotename(fg.name) as nvarchar(max)), N'', '') within group (order by d.destination_id)
	from sys.destination_data_spaces d
		inner join sys.filegroups fg on fg.data_space_id = d.data_space_id
	where d.partition_scheme_id = @OldSchemeID;';

	exec @DatabaseExecutor	@SpecSQL,
							N'@OldFunctionID int, @OldSchemeID int, @PFChanged bit, @EffectiveNewPF nvarchar(128), @EffectiveNewPS nvarchar(128), @PFExistsOther bit output, @PSExistsOther bit output, @PFCollidesSelf bit output, @PSCollidesSelf bit output, @PFParamType nvarchar(300) output, @PFBoundaryList nvarchar(max) output, @PSFileGroupList nvarchar(max) output, @UnsupportedParamType bit output',
							@OldFunctionID = @OldFunctionID, @OldSchemeID = @OldSchemeID, @PFChanged = @PFChanged,
							@EffectiveNewPF = @EffectiveNewPF, @EffectiveNewPS = @EffectiveNewPS,
							@PFExistsOther = @PFExistsOther output, @PSExistsOther = @PSExistsOther output,
							@PFCollidesSelf = @PFCollidesSelf output, @PSCollidesSelf = @PSCollidesSelf output,
							@PFParamType = @PFParamType output, @PFBoundaryList = @PFBoundaryList output,
							@PSFileGroupList = @PSFileGroupList output, @UnsupportedParamType = @UnsupportedParamType output;

	if @PFExistsOther = 1
		throw 50000, 'Target partition function name already exists in the target database.', 1;
	if @PSExistsOther = 1
		throw 50000, 'Target partition scheme name already exists in the target database.', 1;
	if @PFParamType is null or @UnsupportedParamType = 1
		throw 50000, 'Unsupported partition function parameter data type.', 1;
	if @OldSchemeID is not null and @PSFileGroupList is null
		throw 50000, 'Could not resolve filegroup mappings for the source partition scheme.', 1;

	declare	@NeedsTempPF bit = @PFCollidesSelf,
			@NeedsTempPS bit = iif(@OldSchemeID is not null and (@PFCollidesSelf = 1 or @PSCollidesSelf = 1), 1, 0),
			@RangeKeyword nvarchar(10) = iif(@OldBoundaryOnRight = 1, N'right', N'left');

	declare	@UtcNow datetime2(6) = sysutcdatetime(),
			@UtcStamp nvarchar(22);
	select	@UtcStamp = convert(nvarchar(8), @UtcNow, 112)
						+ replace(convert(nvarchar(8), @UtcNow, 108), N':', N'')
						+ N'_' + right(N'000000' + cast(datepart(microsecond, @UtcNow) as nvarchar(6)), 6);

	declare	@TempPFName nvarchar(128) = left(N'PF_RenameTmp_' + @UtcStamp, 128),
			@TempPSName nvarchar(128) = left(N'PS_RenameTmp_' + @UtcStamp, 128);

	create table #PartTables(
								TableOrdinal int identity(1, 1) not null primary key, ObjectID int not null, SchemaID int not null, SchemaName nvarchar(128) not null, TableName nvarchar(128) not null,
								QuotedTable nvarchar(520) not null, TempTableName nvarchar(128), QuotedTempTable nvarchar(520), BaseIndexID int not null, BaseIndexType int not null,
								PartColID int not null, PartColName nvarchar(128) not null, ColumnDefs nvarchar(max), TableOptions nvarchar(max), HeapCompression nvarchar(max),
								OwnerPrincipalID int, OwnerName nvarchar(128), SchemaOwnerID int, HasIdentity bit not null default (0),
								IdentitySeed decimal(38, 0), IdentityIncrement decimal(38, 0), SourceLastValue decimal(38, 0), SourceIdentCurrent decimal(38, 0),
								IdentityMin decimal(38, 0), IdentityMax decimal(38, 0), ReseedValue decimal(38, 0)
							);
	create table #PartIndexes (Ordinal int identity(1, 1) not null primary key, TableOrdinal int not null, ObjectID int not null, IndexID int not null, IndexType int not null, IndexName nvarchar(128) not null, TempConstraintName nvarchar(128), IsPrimaryKey bit not null, IsUniqueConstraint bit not null, IsUnique bit not null, KeyCols nvarchar(max), IncludedCols nvarchar(max), FilterDef nvarchar(max), Options nvarchar(max), CompressionClause nvarchar(max));
	create table #PartFKs (Ordinal int identity(1, 1) not null primary key, FKObjectID int not null, Kind varchar(10) not null, OrigName nvarchar(128) not null, ParentObjectID int not null, ParentSchema nvarchar(128) not null, ParentTable nvarchar(128) not null, RefObjectID int not null, RefSchema nvarchar(128) not null, RefTable nvarchar(128) not null, ParentCols nvarchar(max) not null, RefCols nvarchar(max) not null, DeleteAction varchar(60) not null, UpdateAction varchar(60) not null, IsNotForReplication bit not null, IsDisabled bit not null, IsNotTrusted bit not null);
	create table #PartDefaults (Ordinal int identity(1, 1) not null primary key, QuotedTable nvarchar(520) not null, ColumnName nvarchar(128) not null, OrigName nvarchar(128) not null, Definition nvarchar(max) not null);
	create table #PartChecks (Ordinal int identity(1, 1) not null primary key, QuotedTable nvarchar(520) not null, OrigName nvarchar(128) not null, Definition nvarchar(max) not null, IsNotForReplication bit not null, IsDisabled bit not null, IsNotTrusted bit not null);
	create table #PartTriggers (Ordinal int identity(1, 1) not null primary key, QuotedTable nvarchar(520) not null, TriggerSchema nvarchar(128) not null, TriggerName nvarchar(128) not null, Definition nvarchar(max) not null, IsDisabled bit not null, UsesAnsiNulls bit not null, UsesQuotedIdentifier bit not null, ExecAsPrincipalID int, ExecAsUser nvarchar(128), FirstInsert bit not null, LastInsert bit not null, FirstUpdate bit not null, LastUpdate bit not null, FirstDelete bit not null, LastDelete bit not null);
	create table #PartPerms (Ordinal int identity(1, 1) not null primary key, TableOrdinal int not null, QuotedTable nvarchar(520) not null, StateDesc nvarchar(60) not null, PermissionName nvarchar(128) not null, GranteePrincipalID int not null, GranteeName nvarchar(128) not null, GrantorPrincipalID int not null, GrantorName nvarchar(128), IsOwnerGrant bit not null, EffectiveOwnerID int not null, ColumnName nvarchar(128), GrantDepth int not null, MinorID int not null);
	create table #PartCompSummary (ObjectID int not null, IndexID int not null, CompressionClause nvarchar(max) not null, primary key (ObjectID, IndexID));

	if @OldSchemeID is not null
	begin
		declare	@HasNonTableConsumer bit = 0, @HasStandaloneNCI bit = 0, @TempCollision bit = 0;
		declare	@ConsumerSQL nvarchar(max) = N'
select	@HasNonTableConsumer = iif(exists (
												select	1
												from sys.indexes i
													inner join sys.objects o on o.object_id = i.object_id
												where i.data_space_id = @OldSchemeID
													and o.type <> ''U''
											), 1, 0),
		@HasStandaloneNCI = iif(exists (
											select	1
											from sys.indexes i
												inner join sys.objects o on o.object_id = i.object_id
											where i.data_space_id = @OldSchemeID
												and o.type = ''U''
												and i.index_id > 1
												and not exists (
																	select	1
																	from sys.indexes b
																	where b.object_id = i.object_id
																		and b.index_id in (0, 1)
																		and b.data_space_id = @OldSchemeID
																)
										), 1, 0);

insert into #PartTables(
							ObjectID, SchemaID, SchemaName, TableName, QuotedTable,
							BaseIndexID, BaseIndexType, PartColID, PartColName
						)
	select	t.object_id,
			t.schema_id,
			schema_name(t.schema_id),
			t.name,
			quotename(schema_name(t.schema_id)) + N''.'' + quotename(t.name),
			i.index_id,
			i.type,
			ic.column_id,
			col_name(t.object_id, ic.column_id)
	from sys.indexes i
		inner join sys.tables t on t.object_id = i.object_id
		inner join sys.index_columns ic on ic.object_id = i.object_id and ic.index_id = i.index_id and ic.partition_ordinal = 1
	where i.data_space_id = @OldSchemeID
		and i.index_id in (0, 1)
	order by t.object_id;';

		exec @DatabaseExecutor	@ConsumerSQL,
								N'@OldSchemeID int, @HasNonTableConsumer bit output, @HasStandaloneNCI bit output',
								@OldSchemeID = @OldSchemeID,
								@HasNonTableConsumer = @HasNonTableConsumer output,
								@HasStandaloneNCI = @HasStandaloneNCI output;

		if @HasNonTableConsumer = 1
			throw 50000, 'Partition scheme is referenced by a non-table object (such as a partitioned indexed view), which is not supported.', 1;
		if @HasStandaloneNCI = 1
			throw 50000, 'Partition scheme is referenced by a non-aligned index on a table whose base does not use the same partition scheme.', 1;

		update #PartTables
			set TempTableName = left(TableName, 128 - len(N'_RenTmp_' + @UtcStamp + N'_' + cast(TableOrdinal as nvarchar(10))))
									+ N'_RenTmp_' + @UtcStamp + N'_' + cast(TableOrdinal as nvarchar(10));

		update #PartTables
			set QuotedTempTable = quotename(SchemaName) + N'.' + quotename(TempTableName);

		exec @DatabaseExecutor	N'
select	@TempCollision = iif(
								(@NeedsTempPF = 1 and exists (select 1 from sys.partition_functions where name = @TempPFName))
								or (@NeedsTempPS = 1 and exists (select 1 from sys.partition_schemes where name = @TempPSName))
								or exists (select 1 from #PartTables where object_id(QuotedTempTable) is not null),
								1,
								0
							);',
								N'@NeedsTempPF bit, @NeedsTempPS bit, @TempPFName nvarchar(128), @TempPSName nvarchar(128), @TempCollision bit output',
								@NeedsTempPF = @NeedsTempPF, @NeedsTempPS = @NeedsTempPS,
								@TempPFName = @TempPFName, @TempPSName = @TempPSName,
								@TempCollision = @TempCollision output;

		if @TempCollision = 1
			throw 50000, 'Generated temporary rename object name already exists in the target database.', 1;

		if @IsShowPlan = 0 and exists (select 1 from #PartTables)
		begin
			declare	@PreLockSQL nvarchar(max);
			select	@PreLockSQL = N'declare @LockDummy int; '
									+ string_agg(cast(N'select top (0) @LockDummy = 1 from ' + QuotedTable + N' with (tablockx, holdlock);' as nvarchar(max)), N' ') within group (order by ObjectID)
			from #PartTables;
			exec @DatabaseExecutor @PreLockSQL;
		end;

		if exists (select 1 from #PartTables)
		begin
			declare	@ValidationError nvarchar(2048);
			declare	@ValidateTablesSQL nvarchar(max) = N'
if exists (
				select	1
				from #PartTables t
					inner join sys.indexes i on i.object_id = t.ObjectID
				where i.index_id > 0
					and (
							i.data_space_id <> @OldSchemeID
							or i.type not in (1, 2, 5, 6)
							or i.is_disabled = 1
							or i.is_hypothetical = 1
							or not exists (
												select	1
												from sys.index_columns ic
												where ic.object_id = i.object_id
													and ic.index_id = i.index_id
													and ic.partition_ordinal = 1
													and ic.column_id = t.PartColID
											)
						)
			)
	select	@ValidationError = N''All indexes on partitioned tables must be enabled, partition-aligned on the same scheme and column, and of a supported type (rowstore or columnstore).'';

if @ValidationError is null and exists (
											select	1
											from #PartTables t
												inner join sys.index_columns ic on ic.object_id = t.ObjectID
												cross apply (select (select ic.* for xml raw, type) Metadata) m
											where m.Metadata.exist(''/row[@column_store_order_ordinal > 0 or @data_clustering_ordinal > 0]'') = 1
										)
	select	@ValidationError = N''Ordered or data-clustered columnstore indexes are not supported.'';

if @ValidationError is null and exists (
											select	1
											from #PartTables pt
												inner join sys.tables t on t.object_id = pt.ObjectID
											where t.is_memory_optimized = 1
												or t.temporal_type <> 0
												or t.is_filetable = 1
												or t.is_node = 1
												or t.is_edge = 1
												or t.filestream_data_space_id <> 0
												or t.is_tracked_by_cdc = 1
												or t.is_replicated = 1
												or t.is_merge_published = 1
												or t.is_sync_tran_subscribed = 1
												or t.is_published = 1
										)
	select	@ValidationError = N''Memory-optimized, temporal, FileTable, graph, FILESTREAM, CDC, and replicated tables are not supported.'';

if @ValidationError is null and exists (
											select	1
											from #PartTables pt
												inner join sys.change_tracking_tables ct on ct.object_id = pt.ObjectID
										)
	select	@ValidationError = N''Tables with Change Tracking enabled are not supported.'';

if @ValidationError is null and exists (
											select	1
											from #PartTables pt
												inner join sys.fulltext_indexes ft on ft.object_id = pt.ObjectID
										)
	select	@ValidationError = N''Tables with full-text indexes are not supported.'';

if @ValidationError is null and exists (
											select	1
											from #PartTables pt
												inner join sys.sql_expression_dependencies d on d.referenced_id = pt.ObjectID
												inner join sys.objects o on o.object_id = d.referencing_id
											where d.is_schema_bound_reference = 1
												and o.object_id <> pt.ObjectID
												and o.parent_object_id <> pt.ObjectID
										)
	select	@ValidationError = N''Tables referenced by WITH SCHEMABINDING objects (such as indexed views or schema-bound functions) cannot be switched; drop and recreate those objects around z.usp_RenamePartition in the same transaction.'';

if @ValidationError is null and exists (
											select	1
											from #PartTables pt
												inner join sys.partitions p on p.object_id = pt.ObjectID
												cross apply (select (select p.* for xml raw, type) Metadata) m
											where m.Metadata.exist(''/row[@xml_compression="1"]'') = 1
										)
	select	@ValidationError = N''XML compression is not supported.'';

if @ValidationError is null and exists (
											select	1
											from #PartTables pt
												inner join sys.columns c on c.object_id = pt.ObjectID
											where c.is_sparse = 1
												or c.is_column_set = 1
												or c.generated_always_type <> 0
												or c.is_hidden = 1
												or c.encryption_type is not null
												or c.is_filestream = 1
												or c.rule_object_id <> 0
												or (c.system_type_id in (165, 167, 173, 175) and c.is_ansi_padded = 0)
												or (c.default_object_id <> 0 and not exists (select 1 from sys.default_constraints d where d.object_id = c.default_object_id))
										)
	select	@ValidationError = N''Sparse, column-set, generated, hidden, encrypted, FILESTREAM, rule-bound, legacy ANSI_PADDING OFF, and standalone bound-default columns are not supported.'';

if @ValidationError is null and exists (
											select	1
											from #PartTables pt
												inner join sys.masked_columns mc on mc.object_id = pt.ObjectID
											where mc.is_masked = 1
										)
	select	@ValidationError = N''Masked columns are not supported.'';

if @ValidationError is null and exists (
											select	1
											from #PartTables pt
												inner join sys.triggers tr on tr.parent_id = pt.ObjectID
												left join sys.sql_modules m on m.object_id = tr.object_id
											where tr.is_ms_shipped = 0
												and m.definition is null
										)
	select	@ValidationError = N''Tables with encrypted or non-T-SQL DML triggers are not supported.'';';

			exec @DatabaseExecutor	@ValidateTablesSQL,
									N'@OldSchemeID int, @ValidationError nvarchar(2048) output',
									@OldSchemeID = @OldSchemeID,
									@ValidationError = @ValidationError output;

			if @ValidationError is not null
				throw 50000, @ValidationError, 1;

			declare	@MetadataSQL nvarchar(max) = N'
;with PartComp as
(
	select	p.object_id,
			p.index_id,
			p.partition_number,
			lower(p.data_compression_desc) CompDesc,
			p.partition_number - row_number() over (partition by p.object_id, p.index_id, p.data_compression_desc order by p.partition_number) Grp
	from #PartTables pt
		inner join sys.partitions p on p.object_id = pt.ObjectID
	where p.index_id = 0
		or exists (select 1 from sys.indexes i where i.object_id = p.object_id and i.index_id = p.index_id and i.type in (1, 2, 5, 6))
),
CompRanges as
(
	select	object_id, index_id, CompDesc, min(partition_number) MinPart, max(partition_number) MaxPart
	from PartComp
	group by object_id, index_id, CompDesc, Grp
),
CompByDesc as
(
	select	object_id,
			index_id,
			CompDesc,
			string_agg(cast(iif(MinPart = MaxPart, cast(MinPart as nvarchar(10)), cast(MinPart as nvarchar(10)) + N'' to '' + cast(MaxPart as nvarchar(10))) as nvarchar(max)), N'', '') within group (order by MinPart) RangeList,
			min(MinPart) FirstPart
	from CompRanges
	group by object_id, index_id, CompDesc
)
insert into #PartCompSummary (ObjectID, IndexID, CompressionClause)
	select	object_id,
			index_id,
			iif(count(*) = 1, N''data_compression = '' + max(CompDesc), string_agg(cast(N''data_compression = '' + CompDesc + N'' on partitions ('' + RangeList + N'')'' as nvarchar(max)), N'', '') within group (order by FirstPart))
	from CompByDesc
	group by object_id, index_id;

update pt
	set ColumnDefs = cols.ColumnDefs,
		TableOptions = N''alter table '' + N''{TABLE}'' + N'' set (lock_escalation = '' + lower(t.lock_escalation_desc) + N'');''
						+ case when t.large_value_types_out_of_row = 1 then N'' exec sys.sp_tableoption N'''''' + N''{TABLE_ESC}'' + N'''''', N''''large value types out of row'''', N''''1'''';'' else N'''' end
						+ case when t.text_in_row_limit > 0 then N'' exec sys.sp_tableoption N'''''' + N''{TABLE_ESC}'' + N'''''', N''''text in row'''', N'''''' + convert(nvarchar(10), t.text_in_row_limit) + N'''''';'' else N'''' end,
		HeapCompression = hc.CompressionClause,
		OwnerPrincipalID = o.principal_id,
		OwnerName = case when o.principal_id is not null then user_name(o.principal_id) end,
		SchemaOwnerID = s.principal_id,
		HasIdentity = iif(id.object_id is not null, 1, 0),
		IdentitySeed = convert(decimal(38, 0), id.seed_value),
		IdentityIncrement = convert(decimal(38, 0), id.increment_value),
		SourceLastValue = convert(decimal(38, 0), id.last_value),
		SourceIdentCurrent = case when id.object_id is not null and id.last_value is null then convert(decimal(38, 0), ident_current(pt.QuotedTable)) end,
		IdentityMin = case
							when id.object_id is null then null
							when type_name(id.system_type_id) = N''tinyint'' then cast(0 as decimal(38, 0))
							when type_name(id.system_type_id) = N''smallint'' then cast(-32768 as decimal(38, 0))
							when type_name(id.system_type_id) = N''int'' then cast(-2147483648 as decimal(38, 0))
							when type_name(id.system_type_id) = N''bigint'' then cast(-9223372036854775808 as decimal(38, 0))
							else -cast(replicate(N''9'', id.precision) as decimal(38, 0))
						end,
		IdentityMax = case
							when id.object_id is null then null
							when type_name(id.system_type_id) = N''tinyint'' then cast(255 as decimal(38, 0))
							when type_name(id.system_type_id) = N''smallint'' then cast(32767 as decimal(38, 0))
							when type_name(id.system_type_id) = N''int'' then cast(2147483647 as decimal(38, 0))
							when type_name(id.system_type_id) = N''bigint'' then cast(9223372036854775807 as decimal(38, 0))
							else cast(replicate(N''9'', id.precision) as decimal(38, 0))
						end
from #PartTables pt
	inner join sys.tables t on t.object_id = pt.ObjectID
	inner join sys.objects o on o.object_id = pt.ObjectID
	inner join sys.schemas s on s.schema_id = o.schema_id
	left join #PartCompSummary hc on hc.ObjectID = pt.ObjectID and hc.IndexID = 0
	left join sys.identity_columns id on id.object_id = pt.ObjectID
	cross apply (
					select	stuff(
									(
										select	N'','' + nchar(13) + nchar(10) + nchar(9) + quotename(c.name)
												+ case
													when c.is_computed = 1 then
														N'' as '' + cc.definition + iif(cc.is_persisted = 1, N'' persisted'', N'''')
														+ iif(cc.is_persisted = 1 and c.is_nullable = 0, N'' not null'', N'''')
													else
														N'' ''
														+ case
															when ty.is_user_defined = 1 then quotename(schema_name(ty.schema_id)) + N''.'' + quotename(ty.name)
															else ty.name
																+ case
																	when ty.name in (N''varchar'', N''char'', N''varbinary'', N''binary'') then N''('' + iif(c.max_length = -1, N''max'', convert(nvarchar(10), c.max_length)) + N'')''
																	when ty.name in (N''nvarchar'', N''nchar'') then N''('' + iif(c.max_length = -1, N''max'', convert(nvarchar(10), c.max_length / 2)) + N'')''
																	when ty.name in (N''decimal'', N''numeric'') then N''('' + convert(nvarchar(10), c.precision) + N'','' + convert(nvarchar(10), c.scale) + N'')''
																	when ty.name in (N''datetime2'', N''datetimeoffset'', N''time'') then N''('' + convert(nvarchar(10), c.scale) + N'')''
																	when ty.name = N''float'' then N''('' + convert(nvarchar(10), c.precision) + N'')''
																	when ty.name = N''xml'' and c.xml_collection_id <> 0 then N''('' + iif(c.is_xml_document = 1, N''document '', N''content '') + quotename(schema_name(x.schema_id)) + N''.'' + quotename(x.name) + N'')''
																	else N''''
																end
														end
														+ case when c.collation_name is not null and ty.is_user_defined = 0 then N'' collate '' + c.collation_name else N'''' end
														+ case when c.is_identity = 1 then N'' identity('' + convert(nvarchar(100), ic.seed_value) + N'','' + convert(nvarchar(100), ic.increment_value) + N'')'' + iif(ic.is_not_for_replication = 1, N'' not for replication'', N'''') else N'''' end
														+ iif(c.is_rowguidcol = 1, N'' rowguidcol'', N'''')
														+ iif(c.is_nullable = 1, N'' null'', N'' not null'')
												end
										from sys.columns c
											inner join sys.types ty on ty.user_type_id = c.user_type_id
											left join sys.computed_columns cc on cc.object_id = c.object_id and cc.column_id = c.column_id
											left join sys.identity_columns ic on ic.object_id = c.object_id and ic.column_id = c.column_id
											left join sys.xml_schema_collections x on x.xml_collection_id = c.xml_collection_id
										where c.object_id = pt.ObjectID
										order by c.column_id
										for xml path(''''), type
									).value(''.'', ''nvarchar(max)''),
									1, 1, N''''
								) ColumnDefs
				) cols;

insert into #PartIndexes(
							TableOrdinal, ObjectID, IndexID, IndexType, IndexName,
							IsPrimaryKey, IsUniqueConstraint, IsUnique, KeyCols, IncludedCols,
							FilterDef, Options, CompressionClause
						)
	select	pt.TableOrdinal,
			i.object_id,
			i.index_id,
			i.type,
			i.name,
			i.is_primary_key,
			i.is_unique_constraint,
			i.is_unique,
			k.KeyCols,
			inc.IncCols,
			i.filter_definition,
			case
				when i.type in (1, 2) then
					N''pad_index = '' + iif(i.is_padded = 1, N''on'', N''off'')
					+ case when i.fill_factor > 0 then N'', fillfactor = '' + convert(nvarchar(3), i.fill_factor) else N'''' end
					+ N'', ignore_dup_key = '' + iif(i.ignore_dup_key = 1, N''on'', N''off'')
					+ N'', allow_row_locks = '' + iif(i.allow_row_locks = 1, N''on'', N''off'')
					+ N'', allow_page_locks = '' + iif(i.allow_page_locks = 1, N''on'', N''off'')
					+ N'', optimize_for_sequential_key = '' + iif(im.Metadata.exist(''/row[@optimize_for_sequential_key="1"]'') = 1, N''on'', N''off'')
					+ N'', statistics_norecompute = '' + iif(st.no_recompute = 1, N''on'', N''off'')
				else
					N''compression_delay = '' + convert(nvarchar(10), isnull(i.compression_delay, 0))
			end,
			cs.CompressionClause
	from #PartTables pt
		inner join sys.indexes i on i.object_id = pt.ObjectID
		inner join #PartCompSummary cs on cs.ObjectID = i.object_id and cs.IndexID = i.index_id
		left join sys.stats st on st.object_id = i.object_id and st.stats_id = i.index_id
		cross apply (select (select i.* for xml raw, type) Metadata) im
		cross apply (
						select	string_agg(cast(quotename(col_name(c.object_id, c.column_id)) + iif(c.is_descending_key = 1, N'' desc'', N'' asc'') as nvarchar(max)), N'','') within group (order by c.key_ordinal, c.index_column_id) KeyCols
						from sys.index_columns c
						where c.object_id = i.object_id
							and c.index_id = i.index_id
							and c.key_ordinal > 0
					) k
		cross apply (
						select	string_agg(cast(quotename(col_name(c.object_id, c.column_id)) as nvarchar(max)), N'','') within group (order by c.index_column_id) IncCols
						from sys.index_columns c
						where c.object_id = i.object_id
							and c.index_id = i.index_id
							and c.is_included_column = 1
					) inc
	where i.index_id > 0
	order by pt.TableOrdinal, case when i.index_id = 1 then 0 else 1 end, i.index_id;

insert into #PartFKs(
						FKObjectID, Kind, OrigName, ParentObjectID, ParentSchema, ParentTable,
						RefObjectID, RefSchema, RefTable, ParentCols, RefCols,
						DeleteAction, UpdateAction, IsNotForReplication, IsDisabled, IsNotTrusted
					)
	select	fk.object_id,
			case
				when pt.ObjectID is not null and fk.parent_object_id = fk.referenced_object_id then ''Self''
				when pt.ObjectID is not null and rt.ObjectID is not null then ''Internal''
				when pt.ObjectID is not null then ''Outbound''
				else ''Inbound''
			end,
			fk.name,
			fk.parent_object_id,
			object_schema_name(fk.parent_object_id),
			object_name(fk.parent_object_id),
			fk.referenced_object_id,
			object_schema_name(fk.referenced_object_id),
			object_name(fk.referenced_object_id),
			c.ParentCols,
			c.RefCols,
			replace(fk.delete_referential_action_desc, ''_'', '' ''),
			replace(fk.update_referential_action_desc, ''_'', '' ''),
			fk.is_not_for_replication,
			fk.is_disabled,
			fk.is_not_trusted
	from sys.foreign_keys fk
		left join #PartTables pt on pt.ObjectID = fk.parent_object_id
		left join #PartTables rt on rt.ObjectID = fk.referenced_object_id
		cross apply (
						select	string_agg(cast(quotename(col_name(fkc.parent_object_id, fkc.parent_column_id)) as nvarchar(max)), N'','') within group (order by fkc.constraint_column_id) ParentCols,
								string_agg(cast(quotename(col_name(fkc.referenced_object_id, fkc.referenced_column_id)) as nvarchar(max)), N'','') within group (order by fkc.constraint_column_id) RefCols
						from sys.foreign_key_columns fkc
						where fkc.constraint_object_id = fk.object_id
					) c
	where pt.ObjectID is not null
		or rt.ObjectID is not null
	order by fk.object_id;

insert into #PartDefaults (QuotedTable, ColumnName, OrigName, Definition)
	select	pt.QuotedTable,
			col_name(dc.parent_object_id, dc.parent_column_id),
			dc.name,
			dc.definition
	from #PartTables pt
		inner join sys.default_constraints dc on dc.parent_object_id = pt.ObjectID
	order by pt.TableOrdinal, dc.parent_column_id;

insert into #PartChecks (QuotedTable, OrigName, Definition, IsNotForReplication, IsDisabled, IsNotTrusted)
	select	pt.QuotedTable,
			cc.name,
			cc.definition,
			cc.is_not_for_replication,
			cc.is_disabled,
			cc.is_not_trusted
	from #PartTables pt
		inner join sys.check_constraints cc on cc.parent_object_id = pt.ObjectID
	order by pt.TableOrdinal, cc.object_id;

insert into #PartTriggers(
							QuotedTable, TriggerSchema, TriggerName, Definition, IsDisabled,
							UsesAnsiNulls, UsesQuotedIdentifier, ExecAsPrincipalID, ExecAsUser,
							FirstInsert, LastInsert, FirstUpdate, LastUpdate, FirstDelete, LastDelete
						)
	select	pt.QuotedTable,
			object_schema_name(tr.object_id),
			tr.name,
			m.definition,
			tr.is_disabled,
			m.uses_ansi_nulls,
			m.uses_quoted_identifier,
			m.execute_as_principal_id,
			case when m.execute_as_principal_id > 0 then user_name(m.execute_as_principal_id) end,
			isnull(objectproperty(tr.object_id, ''ExecIsFirstInsertTrigger''), 0),
			isnull(objectproperty(tr.object_id, ''ExecIsLastInsertTrigger''), 0),
			isnull(objectproperty(tr.object_id, ''ExecIsFirstUpdateTrigger''), 0),
			isnull(objectproperty(tr.object_id, ''ExecIsLastUpdateTrigger''), 0),
			isnull(objectproperty(tr.object_id, ''ExecIsFirstDeleteTrigger''), 0),
			isnull(objectproperty(tr.object_id, ''ExecIsLastDeleteTrigger''), 0)
	from #PartTables pt
		inner join sys.triggers tr on tr.parent_id = pt.ObjectID
		inner join sys.sql_modules m on m.object_id = tr.object_id
	where tr.is_ms_shipped = 0
		and m.definition is not null
	order by pt.TableOrdinal, tr.object_id;

;with RawPerms as
(
	select	pt.TableOrdinal,
			pt.QuotedTable,
			p.major_id,
			p.minor_id,
			p.permission_name PermissionName,
			p.state_desc StateDesc,
			p.grantor_principal_id GrantorPrincipalID,
			p.grantee_principal_id GranteePrincipalID,
			user_name(p.grantor_principal_id) GrantorName,
			user_name(p.grantee_principal_id) GranteeName,
			case when p.minor_id > 0 then col_name(p.major_id, p.minor_id) end ColumnName,
			isnull(pt.OwnerPrincipalID, pt.SchemaOwnerID) EffectiveOwnerID,
			iif(p.grantor_principal_id = isnull(pt.OwnerPrincipalID, pt.SchemaOwnerID), 1, 0) IsOwnerGrant
	from #PartTables pt
		inner join sys.database_permissions p on p.class = 1 and p.major_id = pt.ObjectID
	where p.state_desc in (''GRANT'', ''GRANT_WITH_GRANT_OPTION'', ''DENY'', ''REVOKE'')
),
GrantChain as
(
	select	r.TableOrdinal, r.major_id, r.minor_id, r.PermissionName, r.StateDesc, r.GrantorPrincipalID, r.GranteePrincipalID,
			0 Depth,
			cast(N'','' + cast(r.GrantorPrincipalID as nvarchar(20)) + N'','' + cast(r.GranteePrincipalID as nvarchar(20)) + N'','' as nvarchar(max)) Visited
	from RawPerms r
	where r.IsOwnerGrant = 1
	union all
	select	c.TableOrdinal, c.major_id, c.minor_id, c.PermissionName, c.StateDesc, c.GrantorPrincipalID, c.GranteePrincipalID,
			p.Depth + 1,
			p.Visited + cast(c.GranteePrincipalID as nvarchar(20)) + N'',''
	from GrantChain p
		inner join RawPerms c on c.TableOrdinal = p.TableOrdinal
			and c.major_id = p.major_id
			and c.PermissionName = p.PermissionName
			and c.GrantorPrincipalID = p.GranteePrincipalID
			and c.IsOwnerGrant = 0
			and (c.minor_id = p.minor_id or p.minor_id = 0)
	where p.StateDesc = ''GRANT_WITH_GRANT_OPTION''
		and p.Depth < 32
		and charindex(N'','' + cast(c.GranteePrincipalID as nvarchar(20)) + N'','', p.Visited) = 0
),
PermDepth as
(
	select	TableOrdinal, major_id, minor_id, PermissionName, GrantorPrincipalID, GranteePrincipalID,
			min(Depth) GrantDepth
	from GrantChain
	group by TableOrdinal, major_id, minor_id, PermissionName, GrantorPrincipalID, GranteePrincipalID
)
insert into #PartPerms(
							TableOrdinal, QuotedTable, StateDesc, PermissionName, GranteePrincipalID, GranteeName,
							GrantorPrincipalID, GrantorName, IsOwnerGrant, EffectiveOwnerID, ColumnName, GrantDepth, MinorID
						)
	select	r.TableOrdinal,
			r.QuotedTable,
			r.StateDesc,
			r.PermissionName,
			r.GranteePrincipalID,
			r.GranteeName,
			r.GrantorPrincipalID,
			r.GrantorName,
			r.IsOwnerGrant,
			r.EffectiveOwnerID,
			r.ColumnName,
			isnull(d.GrantDepth, 999),
			r.minor_id
	from RawPerms r
		left join PermDepth d on d.TableOrdinal = r.TableOrdinal
			and d.major_id = r.major_id
			and d.minor_id = r.minor_id
			and d.PermissionName = r.PermissionName
			and d.GrantorPrincipalID = r.GrantorPrincipalID
			and d.GranteePrincipalID = r.GranteePrincipalID
	where r.GranteePrincipalID <> r.EffectiveOwnerID
	order by r.TableOrdinal,
		isnull(d.GrantDepth, 999),
		r.minor_id,
		case r.StateDesc when ''GRANT_WITH_GRANT_OPTION'' then 1 when ''GRANT'' then 2 when ''DENY'' then 3 else 4 end,
		r.GranteePrincipalID,
		r.GrantorPrincipalID,
		r.PermissionName;';

			exec @DatabaseExecutor @MetadataSQL;

			if exists (
							select	1
							from #PartTables
							where HasIdentity = 1
								and SourceLastValue is not null
								and (
										(IdentityIncrement > 0 and SourceLastValue > IdentityMax - IdentityIncrement)
										or (IdentityIncrement < 0 and SourceLastValue < IdentityMin - IdentityIncrement)
									)
						)
				throw 50000, 'Cannot reseed a recreated partitioned table because the source identity value is exhausted.', 1;

			update #PartTables
				set ReseedValue = case
										when SourceLastValue is not null then SourceLastValue + IdentityIncrement
										when SourceIdentCurrent is not null and SourceIdentCurrent <> IdentitySeed then SourceIdentCurrent
									end
			where HasIdentity = 1;

			update #PartIndexes
				set TempConstraintName = left(N'KC_RenTmp_' + @UtcStamp + N'_' + cast(TableOrdinal as nvarchar(10)) + N'_' + cast(IndexID as nvarchar(10)), 128)
			where IsPrimaryKey = 1
				or IsUniqueConstraint = 1;
		end;
	end;

	-- Build ordered DDL plan.
	-- 1. Lock all involved tables (partitioned tables, external inbound children, external outbound parents) in deterministic object_id order.
	insert into #RenameScript (PartName, Definition)
		select	'Lock', N'declare @LockDummy int; select top (0) @LockDummy = 1 from ' + l.QuotedName + N' with (tablockx, holdlock);'
		from (
				select	ObjectID, QuotedTable QuotedName
				from #PartTables
				union
				select	ParentObjectID ObjectID, quotename(ParentSchema) + N'.' + quotename(ParentTable) QuotedName
				from #PartFKs
				where Kind = 'Inbound'
				union
				select	RefObjectID ObjectID, quotename(RefSchema) + N'.' + quotename(RefTable) QuotedName
				from #PartFKs
				where Kind = 'Outbound'
			) l
		order by l.ObjectID;

	declare	@CreatePFBody nvarchar(max) = N' (' + @PFParamType + N') as range ' + @RangeKeyword + N' for values (' + isnull(@PFBoundaryList, N'') + N');',
			@TableOrdinal int, @QuotedTable nvarchar(520), @QuotedTempTable nvarchar(520), @SchemaName nvarchar(128), @TableName nvarchar(128),
			@BaseIndexID int, @PartColName nvarchar(128), @ColumnDefs nvarchar(max), @TableOptions nvarchar(max), @HeapCompression nvarchar(max);

	if @OldSchemeID is null
	begin
		-- Unused partition function (0 schemes).
		if @NeedsTempPF = 1
		begin
			insert into #RenameScript (PartName, Definition)
				values	('Drop Old PF', N'drop partition function ' + quotename(@OldPFName) + N';'),
						('Create New PF', N'create partition function ' + quotename(@EffectiveNewPF) + @CreatePFBody);
		end
		else
		begin
			insert into #RenameScript (PartName, Definition)
				values	('Create New PF', N'create partition function ' + quotename(@EffectiveNewPF) + @CreatePFBody),
						('Drop Old PF', N'drop partition function ' + quotename(@OldPFName) + N';');
		end;
	end
	else
	begin
		-- 1-hop (@NeedsTempPS = 0) or 2-hop (@NeedsTempPS = 1) partition switch path.
		declare	@Hop int = 1, @MaxHop int = iif(@NeedsTempPS = 1, 2, 1),
				@HoldPFName nvarchar(128) = case
												when @NeedsTempPF = 1 then @TempPFName
												when @PFChanged = 1 then @EffectiveNewPF
												else @OldPFName
											end,
				@HopPS nvarchar(128), @UseOrigConstraintNames bit, @RenameAfterDrop bit, @SwapSrcDst bit,
				@CreateTblPart varchar(40), @OptTblPart varchar(40), @CreateIdxPart varchar(40), @SwitchPart varchar(40), @DropTblPart varchar(40),
				@HopSrcTable nvarchar(520), @HopDstTable nvarchar(520);

		if @NeedsTempPS = 0
		begin
			if @PFChanged = 1
				insert into #RenameScript (PartName, Definition)
					values ('Create New PF', N'create partition function ' + quotename(@EffectiveNewPF) + @CreatePFBody);

			insert into #RenameScript (PartName, Definition)
				values ('Create New PS', N'create partition scheme ' + quotename(@EffectiveNewPS) + N' as partition ' + quotename(@EffectiveNewPF) + N' to (' + @PSFileGroupList + N');');
		end
		else
		begin
			if @NeedsTempPF = 1
				insert into #RenameScript (PartName, Definition)
					values ('Create Temp PF', N'create partition function ' + quotename(@TempPFName) + @CreatePFBody);
			else if @PFChanged = 1
				insert into #RenameScript (PartName, Definition)
					values ('Create New PF', N'create partition function ' + quotename(@EffectiveNewPF) + @CreatePFBody);

			insert into #RenameScript (PartName, Definition)
				values ('Create Temp PS', N'create partition scheme ' + quotename(@TempPSName) + N' as partition ' + quotename(@HoldPFName) + N' to (' + @PSFileGroupList + N');');
		end;

		insert into #RenameScript (PartName, Definition)
			select	'Drop FK',
					N'alter table ' + quotename(ParentSchema) + N'.' + quotename(ParentTable) + N' drop constraint ' + quotename(OrigName) + N';'
			from #PartFKs
			order by Ordinal;

		while @Hop <= @MaxHop
		begin
			if @NeedsTempPS = 0
				select	@HopPS = @EffectiveNewPS, @UseOrigConstraintNames = 0, @RenameAfterDrop = 1, @SwapSrcDst = 0,
						@CreateTblPart = 'Create Staging Table', @OptTblPart = 'Staging Table Options',
						@CreateIdxPart = 'Create Staging Index', @SwitchPart = 'Switch Partitions', @DropTblPart = 'Drop Old Table';
			else if @Hop = 1
				select	@HopPS = @TempPSName, @UseOrigConstraintNames = 0, @RenameAfterDrop = 0, @SwapSrcDst = 0,
						@CreateTblPart = 'Create Hold Table', @OptTblPart = 'Hold Table Options',
						@CreateIdxPart = 'Create Hold Index', @SwitchPart = 'Switch Out Partitions', @DropTblPart = 'Drop Old Table';
			else
				select	@HopPS = @EffectiveNewPS, @UseOrigConstraintNames = 1, @RenameAfterDrop = 0, @SwapSrcDst = 1,
						@CreateTblPart = 'Create Final Table', @OptTblPart = 'Final Table Options',
						@CreateIdxPart = 'Create Final Index', @SwitchPart = 'Switch In Partitions', @DropTblPart = 'Drop Hold Table';

			declare cHopTables cursor local static forward_only for
				select	TableOrdinal, QuotedTable, QuotedTempTable, SchemaName, TableName, BaseIndexID, PartColName, ColumnDefs, TableOptions, HeapCompression
				from #PartTables
				order by TableOrdinal;
			open cHopTables;
			fetch next from cHopTables into @TableOrdinal, @QuotedTable, @QuotedTempTable, @SchemaName, @TableName, @BaseIndexID, @PartColName, @ColumnDefs, @TableOptions, @HeapCompression;
			while @@fetch_status = 0
			begin
				select	@HopSrcTable = iif(@SwapSrcDst = 1, @QuotedTempTable, @QuotedTable),
						@HopDstTable = iif(@SwapSrcDst = 1, @QuotedTable, @QuotedTempTable);

				insert into #RenameScript (PartName, Definition)
					values (
								@CreateTblPart,
								N'create table ' + @HopDstTable + nchar(13) + nchar(10)
								+ N'(' + @ColumnDefs + nchar(13) + nchar(10)
								+ N') on ' + quotename(@HopPS) + N'(' + quotename(@PartColName) + N')'
								+ case when @BaseIndexID = 0 and @HeapCompression is not null then N' with (' + @HeapCompression + N')' else N'' end
								+ N';'
							);

				insert into #RenameScript (PartName, Definition)
					values (@OptTblPart, replace(replace(@TableOptions, N'{TABLE_ESC}', replace(@HopDstTable, N'''', N'''''')), N'{TABLE}', @HopDstTable));

				insert into #RenameScript (PartName, Definition)
					select	@CreateIdxPart,
							case
								when IndexType in (1, 2) then
									case
										when IsPrimaryKey = 1 or IsUniqueConstraint = 1 then
											N'alter table ' + @HopDstTable + N' add constraint ' + quotename(iif(@UseOrigConstraintNames = 1, IndexName, TempConstraintName))
											+ iif(IsPrimaryKey = 1, N' primary key ', N' unique ') + iif(IndexType = 1, N'clustered', N'nonclustered')
										else
											N'create ' + iif(IsUnique = 1, N'unique ', N'') + iif(IndexType = 1, N'clustered', N'nonclustered')
											+ N' index ' + quotename(IndexName) + N' on ' + @HopDstTable
									end
									+ N' (' + KeyCols + N')'
									+ isnull(N' include (' + IncludedCols + N')', N'')
									+ isnull(N' where ' + FilterDef, N'')
									+ N' with (' + Options + N', ' + CompressionClause + N') on ' + quotename(@HopPS) + N'(' + quotename(@PartColName) + N');'
								else
									N'create ' + iif(IndexType = 5, N'clustered', N'nonclustered') + N' columnstore index ' + quotename(IndexName)
									+ N' on ' + @HopDstTable
									+ case when IndexType = 6 then N' (' + IncludedCols + N')' else N'' end
									+ isnull(N' where ' + FilterDef, N'')
									+ N' with (' + Options + N', ' + CompressionClause + N') on ' + quotename(@HopPS) + N'(' + quotename(@PartColName) + N');'
							end
					from #PartIndexes
					where TableOrdinal = @TableOrdinal
					order by Ordinal;

				insert into #RenameScript (PartName, Definition)
					values (
								@SwitchPart,
								N'declare @p int = 1; while @p <= ' + cast(@OldFanout as nvarchar(10))
								+ N' begin alter table ' + @HopSrcTable + N' switch partition @p to ' + @HopDstTable + N' partition @p; select @p += 1; end;'
							);

				insert into #RenameScript (PartName, Definition)
					values (@DropTblPart, N'drop table ' + @HopSrcTable + N';');

				if @RenameAfterDrop = 1
				begin
					insert into #RenameScript (PartName, Definition)
						values (
									'Rename Table',
									N'exec sys.sp_rename @objname = N''' + replace(@HopDstTable, N'''', N'''''')
									+ N''', @newname = N''' + replace(@TableName, N'''', N'''''') + N''', @objtype = N''OBJECT'';'
								);

					insert into #RenameScript (PartName, Definition)
						select	'Rename Constraint',
								N'exec sys.sp_rename @objname = N''' + replace(quotename(@SchemaName) + N'.' + quotename(TempConstraintName), N'''', N'''''')
								+ N''', @newname = N''' + replace(IndexName, N'''', N'''''') + N''', @objtype = N''OBJECT'';'
						from #PartIndexes
						where TableOrdinal = @TableOrdinal
							and (IsPrimaryKey = 1 or IsUniqueConstraint = 1)
						order by Ordinal;
				end;

				fetch next from cHopTables into @TableOrdinal, @QuotedTable, @QuotedTempTable, @SchemaName, @TableName, @BaseIndexID, @PartColName, @ColumnDefs, @TableOptions, @HeapCompression;
			end;
			close cHopTables;
			deallocate cHopTables;

			if @Hop = 1
			begin
				insert into #RenameScript (PartName, Definition)
					values ('Drop Old PS', N'drop partition scheme ' + quotename(@OldPSName) + N';');

				if @PFChanged = 1
					insert into #RenameScript (PartName, Definition)
						values ('Drop Old PF', N'drop partition function ' + quotename(@OldPFName) + N';');

				if @NeedsTempPS = 1
				begin
					if @NeedsTempPF = 1
						insert into #RenameScript (PartName, Definition)
							values ('Create New PF', N'create partition function ' + quotename(@EffectiveNewPF) + @CreatePFBody);

					insert into #RenameScript (PartName, Definition)
						values ('Create New PS', N'create partition scheme ' + quotename(@EffectiveNewPS) + N' as partition ' + quotename(@EffectiveNewPF) + N' to (' + @PSFileGroupList + N');');
				end;
			end;

			select	@Hop += 1;
		end;

		if @NeedsTempPS = 1
		begin
			insert into #RenameScript (PartName, Definition)
				values ('Drop Temp PS', N'drop partition scheme ' + quotename(@TempPSName) + N';');

			if @NeedsTempPF = 1
				insert into #RenameScript (PartName, Definition)
					values ('Drop Temp PF', N'drop partition function ' + quotename(@TempPFName) + N';');
		end;
	end;

	-- Restore table-level metadata once onto the final tables.
	insert into #RenameScript (PartName, Definition)
		select	'Add Default',
				N'alter table ' + QuotedTable + N' add constraint ' + quotename(OrigName)
				+ N' default ' + Definition + N' for ' + quotename(ColumnName) + N';'
		from #PartDefaults
		order by Ordinal;

	insert into #RenameScript (PartName, Definition)
		select	'Add Check',
				N'alter table ' + QuotedTable + N' '
				+ iif(isnull(@WithCheck, 1) = 1 and IsNotTrusted = 0 and IsDisabled = 0, N'with check', N'with nocheck')
				+ N' add constraint ' + quotename(OrigName)
				+ N' check ' + iif(IsNotForReplication = 1, N'not for replication ', N'') + Definition + N';'
		from #PartChecks
		order by Ordinal;

	insert into #RenameScript (PartName, Definition)
		select	'Disable Check',
				N'alter table ' + QuotedTable + N' nocheck constraint ' + quotename(OrigName) + N';'
		from #PartChecks
		where IsDisabled = 1
		order by Ordinal;

	insert into #RenameScript (PartName, Definition)
		select	'Add FK',
				N'alter table ' + quotename(ParentSchema) + N'.' + quotename(ParentTable)
				+ N' ' + iif(isnull(@WithCheck, 1) = 1 and IsNotTrusted = 0 and IsDisabled = 0, N'with check', N'with nocheck')
				+ N' add constraint ' + quotename(OrigName)
				+ N' foreign key (' + ParentCols + N') references '
				+ quotename(RefSchema) + N'.' + quotename(RefTable)
				+ N' (' + RefCols + N')'
				+ N' on delete ' + lower(DeleteAction)
				+ N' on update ' + lower(UpdateAction)
				+ iif(IsNotForReplication = 1, N' not for replication', N'') + N';'
		from #PartFKs
		order by Ordinal;

	insert into #RenameScript (PartName, Definition)
		select	'Disable FK',
				N'alter table ' + quotename(ParentSchema) + N'.' + quotename(ParentTable)
				+ N' nocheck constraint ' + quotename(OrigName) + N';'
		from #PartFKs
		where IsDisabled = 1
		order by Ordinal;

	insert into #RenameScript (PartName, Definition)
		select	'Object Ownership',
				N'alter authorization on object::' + QuotedTable + N' to ' + quotename(OwnerName) + N';'
		from #PartTables
		where OwnerPrincipalID is not null
			and OwnerName is not null
		order by TableOrdinal;

	insert into #RenameScript (PartName, Definition)
		select	'Permission',
				case StateDesc
					when 'DENY' then N'deny '
					when 'REVOKE' then N'revoke '
					else N'grant '
				end
				+ lower(PermissionName)
				+ N' on object::' + QuotedTable
				+ isnull(N' (' + quotename(ColumnName) + N')', N'')
				+ iif(StateDesc = 'REVOKE', N' from ', N' to ') + quotename(GranteeName)
				+ case StateDesc
					when 'GRANT_WITH_GRANT_OPTION' then N' with grant option'
					when 'REVOKE' then N' cascade'
					else N''
				end
				+ iif(IsOwnerGrant = 0 and GrantorPrincipalID <> EffectiveOwnerID and GrantorName is not null, N' as ' + quotename(GrantorName), N'')
				+ N';'
		from #PartPerms
		order by TableOrdinal,
			GrantDepth,
			MinorID,
			case StateDesc when 'GRANT_WITH_GRANT_OPTION' then 1 when 'GRANT' then 2 when 'DENY' then 3 else 4 end,
			Ordinal;

	insert into #RenameScript (PartName, Definition)
		select	'Add Trigger',
				N'exec sys.sp_executesql N''set ansi_nulls ' + iif(UsesAnsiNulls = 1, N'on', N'off')
				+ N'; set quoted_identifier ' + iif(UsesQuotedIdentifier = 1, N'on', N'off')
				+ N'; exec(@Def); if not exists (select 1 from sys.triggers where parent_id = object_id(@Src) and name = @TrgName and object_schema_name(object_id) = @TrgSchema) throw 50000, ''''Recreated trigger did not bind to the renamed partitioned table; ensure trigger and table names are schema-qualified and not renamed via sp_rename.'''', 1;'
				+ case
					when ExecAsPrincipalID > 0 and ExecAsUser is not null then
						N' if isnull((select execute_as_principal_id from sys.sql_modules where object_id = object_id(@TrgFull)), -999) <> @ExecAsID begin exec(N''''drop trigger '''' + @TrgFull + N'''';''''); execute as user = @ExecAsUser; exec(@Def); revert; if not exists (select 1 from sys.triggers where parent_id = object_id(@Src) and name = @TrgName and object_schema_name(object_id) = @TrgSchema) or isnull((select execute_as_principal_id from sys.sql_modules where object_id = object_id(@TrgFull)), -999) <> @ExecAsID throw 50000, ''''Failed to preserve EXECUTE AS principal on recreated trigger.'''', 1; end;'
					else N''
				end
				+ N''', N''@Def nvarchar(max), @Src nvarchar(520), @TrgSchema sysname, @TrgName sysname'
				+ iif(ExecAsPrincipalID > 0 and ExecAsUser is not null, N', @TrgFull nvarchar(520), @ExecAsID int, @ExecAsUser sysname', N'')
				+ N''', @Def = N''' + replace(Definition, N'''', N'''''')
				+ N''', @Src = N''' + replace(QuotedTable, N'''', N'''''')
				+ N''', @TrgSchema = N''' + replace(TriggerSchema, N'''', N'''''')
				+ N''', @TrgName = N''' + replace(TriggerName, N'''', N'''''')
				+ case
					when ExecAsPrincipalID > 0 and ExecAsUser is not null then
						N''', @TrgFull = N''' + replace(quotename(TriggerSchema) + N'.' + quotename(TriggerName), N'''', N'''''')
						+ N''', @ExecAsID = ' + cast(ExecAsPrincipalID as nvarchar(20))
						+ N', @ExecAsUser = N''' + replace(ExecAsUser, N'''', N'''''')
					else N''
				end
				+ N''';'
		from #PartTriggers
		order by Ordinal;

	insert into #RenameScript (PartName, Definition)
		select	'Disable Trigger',
				N'disable trigger ' + quotename(TriggerSchema) + N'.' + quotename(TriggerName) + N' on ' + QuotedTable + N';'
		from #PartTriggers
		where IsDisabled = 1
		order by Ordinal;

	insert into #RenameScript (PartName, Definition)
		select	'Trigger Order',
				N'exec sys.sp_settriggerorder @triggername = N''' + replace(quotename(t.TriggerSchema) + N'.' + quotename(t.TriggerName), N'''', N'''''')
				+ N''', @order = ''' + o.OrderName + N''', @stmttype = ''' + o.StmtType + N''';'
		from #PartTriggers t
			cross apply (values
							(t.FirstInsert, 'First', 'INSERT'),
							(t.LastInsert, 'Last', 'INSERT'),
							(t.FirstUpdate, 'First', 'UPDATE'),
							(t.LastUpdate, 'Last', 'UPDATE'),
							(t.FirstDelete, 'First', 'DELETE'),
							(t.LastDelete, 'Last', 'DELETE')
						) o(IsSet, OrderName, StmtType)
		where o.IsSet = 1
		order by t.Ordinal;

	insert into #RenameScript (PartName, Definition)
		select	'Identity Reseed',
				N'dbcc checkident(N''' + replace(QuotedTable, N'''', N'''''') + N''', reseed, ' + cast(ReseedValue as nvarchar(40)) + N') with no_infomsgs;'
		from #PartTables
		where ReseedValue is not null
		order by TableOrdinal;

	if @IsShowPlan = 1
	begin
		select	Ordinal, PartName, Definition
		from #RenameScript
		order by Ordinal;
		return;
	end;

	declare	@SQL nvarchar(max);
	begin try
		save tran z_usp_RenamePartition;
		declare cRenameSteps cursor local static forward_only for
			select	Definition
			from #RenameScript
			order by Ordinal;
		open cRenameSteps;
		fetch next from cRenameSteps into @SQL;
		while @@fetch_status = 0
		begin
			exec @DatabaseExecutor @SQL;
			fetch next from cRenameSteps into @SQL;
		end;
		close cRenameSteps;
		deallocate cRenameSteps;
	end try
	begin catch
		if xact_state() = 1
			rollback tran z_usp_RenamePartition;
		throw;
	end catch;
end
go
