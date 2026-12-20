/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/modules/1070%20Procedures/z.usp_CopyTableIdentity.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/docs/reference/schema-copy.md#cross-database-metadata-copy-primitives

Synchronizes IDENTITY current values from tables in a source database to matching tables
in a target database using overflow-proof decimal(38, 0) calculations and clean unguarded
DBCC CHECKIDENT statements.
*/
create or alter procedure z.usp_CopyTableIdentity
(
	@SourceDatabaseName nvarchar(max) = null,
	@TargetDatabaseName nvarchar(max) = null,
	@SchemaName nvarchar(258) = null,
	@TableName nvarchar(258) = null,
	@ExcludeSchemaZ bit = null,
	@ContinueOnError bit = 1,
	@ShowPlan tinyint = 0,
	@PlanJson nvarchar(max) = null output
)
as
begin
	set nocount on;
	declare	@PlanMode tinyint = isnull(@ShowPlan, 0),
			@IsContinue bit = isnull(@ContinueOnError, 1),
			@CleanSchema nvarchar(258) = nullif(trim(@SchemaName), N''),
			@CleanTable nvarchar(258) = nullif(trim(@TableName), N'');

	if @PlanMode not in (0, 1, 2)
		throw 50000, '@ShowPlan must be 0, 1, or 2.', 1;

	declare	@SourceDatabase sysname = z.fn_ResolveDatabaseName(@SourceDatabaseName);
	if @SourceDatabase is null
		throw 50000, '@SourceDatabaseName must identify an existing online accessible database.', 1;

	declare	@TargetDatabase sysname;
	if @TargetDatabaseName is not null
	begin
		select	@TargetDatabase = z.fn_ResolveDatabaseName(@TargetDatabaseName);
		if @TargetDatabase is null
			throw 50000, '@TargetDatabaseName must identify an existing online accessible database.', 1;
	end;
	if @PlanMode = 0
	begin
		if @TargetDatabase is null
			throw 50000, '@TargetDatabaseName is required when @ShowPlan = 0.', 1;
		if db_id(@SourceDatabase) = db_id(@TargetDatabase)
			throw 50000, '@SourceDatabaseName and @TargetDatabaseName must be different databases.', 1;
	end;

	declare	@SourceExec nvarchar(300) = quotename(@SourceDatabase) + N'.sys.sp_executesql',
			@TargetExec nvarchar(300) = case when @TargetDatabase is not null then quotename(@TargetDatabase) + N'.sys.sp_executesql' end,
			@HasSchemaZ bit = 0;

	if @ExcludeSchemaZ is null and @CleanSchema is null
	begin
		if db_id(@SourceDatabase) = db_id()
			select	@HasSchemaZ = 1;
		else
			exec @SourceExec	N'select @HasSchemaZ = iif(object_id(N''z.Systems'', N''U'') is not null, 1, 0);',
								N'@HasSchemaZ bit output',
								@HasSchemaZ = @HasSchemaZ output;
	end;
	declare	@SkipSchemaZ bit = isnull(@ExcludeSchemaZ, @HasSchemaZ);

	create table #IdentState(
								Ordinal int identity(1, 1) not null primary key, SchemaName nvarchar(128) not null, TableName nvarchar(128) not null,
								QuotedName nvarchar(520) not null, SourceSeed decimal(38, 0) not null, IncrementValue decimal(38, 0) not null,
								SourceLastValue decimal(38, 0), SourceIdentCurrent decimal(38, 0),
								HasTargetIdentity bit not null default (0), TargetLastValue decimal(38, 0), TargetIdentCurrent decimal(38, 0),
								TargetMin decimal(38, 0), TargetMax decimal(38, 0), ReseedValue decimal(38, 0), ExhaustedWarning bit not null default (0)
							);
	create table #Script (Ordinal int identity(1, 1) not null primary key, PartName varchar(40) not null, Definition nvarchar(max) not null);

	declare	@SourceSQL nvarchar(max) = N'
declare	@UnquotedSchema nvarchar(128) = iif(left(@CleanSchema, 1) = N''['' and right(@CleanSchema, 1) = N'']'', parsename(@CleanSchema, 1), null),
		@UnquotedTable nvarchar(128) = iif(left(@CleanTable, 1) = N''['' and right(@CleanTable, 1) = N'']'', parsename(@CleanTable, 1), null);

insert into #IdentState(
							SchemaName, TableName, QuotedName, SourceSeed, IncrementValue,
							SourceLastValue, SourceIdentCurrent
						)
	select	s.name, t.name, quotename(s.name) + N''.'' + quotename(t.name),
			convert(decimal(38, 0), ic.seed_value),
			convert(decimal(38, 0), ic.increment_value),
			convert(decimal(38, 0), ic.last_value),
			case when ic.last_value is null then convert(decimal(38, 0), ident_current(quotename(s.name) + N''.'' + quotename(t.name))) end
	from sys.identity_columns ic
		inner join sys.tables t on t.object_id = ic.object_id
		inner join sys.schemas s on s.schema_id = t.schema_id
	where t.is_ms_shipped = 0
		and s.name not in (N''sys'', N''INFORMATION_SCHEMA'')
		and (@SkipSchemaZ = 0 or s.name <> N''z'')
		and (@CleanSchema is null or s.name = isnull(@UnquotedSchema, @CleanSchema))
		and (@CleanTable is null or t.name = isnull(@UnquotedTable, @CleanTable))
	order by s.name, t.name;';

	exec @SourceExec	@SourceSQL,
						N'@CleanSchema nvarchar(258), @CleanTable nvarchar(258), @SkipSchemaZ bit',
						@CleanSchema = @CleanSchema,
						@CleanTable = @CleanTable,
						@SkipSchemaZ = @SkipSchemaZ;

	if @TargetDatabase is not null
	begin
		declare	@TargetSQL nvarchar(max) = N'
update i
	set HasTargetIdentity = 1,
		QuotedName = quotename(s.name) + N''.'' + quotename(t.name),
		IncrementValue = convert(decimal(38, 0), ti.increment_value),
		TargetLastValue = convert(decimal(38, 0), ti.last_value),
		TargetIdentCurrent = case when ti.last_value is null then convert(decimal(38, 0), ident_current(quotename(s.name) + N''.'' + quotename(t.name))) end,
		TargetMin = case
						when type_name(ti.system_type_id) = N''tinyint'' then cast(0 as decimal(38, 0))
						when type_name(ti.system_type_id) = N''smallint'' then cast(-32768 as decimal(38, 0))
						when type_name(ti.system_type_id) = N''int'' then cast(-2147483648 as decimal(38, 0))
						when type_name(ti.system_type_id) = N''bigint'' then cast(-9223372036854775808 as decimal(38, 0))
						else -cast(replicate(N''9'', ti.precision) as decimal(38, 0))
					end,
		TargetMax = case
						when type_name(ti.system_type_id) = N''tinyint'' then cast(255 as decimal(38, 0))
						when type_name(ti.system_type_id) = N''smallint'' then cast(32767 as decimal(38, 0))
						when type_name(ti.system_type_id) = N''int'' then cast(2147483647 as decimal(38, 0))
						when type_name(ti.system_type_id) = N''bigint'' then cast(9223372036854775807 as decimal(38, 0))
						else cast(replicate(N''9'', ti.precision) as decimal(38, 0))
					end
from #IdentState i
	inner join sys.schemas s on s.name = i.SchemaName collate database_default
	inner join sys.tables t on t.schema_id = s.schema_id and t.name = i.TableName collate database_default
	inner join sys.identity_columns ti on ti.object_id = t.object_id;';

		exec @TargetExec @TargetSQL;

		update #IdentState
			set ExhaustedWarning = 1
		where HasTargetIdentity = 1
			and SourceLastValue is not null
			and TargetLastValue is null
			and case
					when IncrementValue > 0 then iif(SourceLastValue > TargetMax - IncrementValue, 1, 0)
					else iif(SourceLastValue < TargetMin - IncrementValue, 1, 0)
				end = 1;

		if exists (select 1 from #IdentState where ExhaustedWarning = 1)
		begin
			if @IsContinue = 0 and @PlanMode = 0
				throw 50000, 'Cannot reseed an unpopulated target table because the source identity value is exhausted.', 1;

			declare	@WarnMsg nvarchar(max);
			declare cExhausted cursor local static forward_only read_only for
				select	N'Warning [z.usp_CopyTableIdentity]: Cannot reseed unpopulated target table ' + QuotedName + N' because source identity is exhausted.'
				from #IdentState
				where ExhaustedWarning = 1
				order by Ordinal;
			open cExhausted;
			fetch next from cExhausted into @WarnMsg;
			while @@fetch_status = 0
			begin
				print @WarnMsg;
				fetch next from cExhausted into @WarnMsg;
			end;
			close cExhausted;
			deallocate cExhausted;
		end;

		update #IdentState
			set ReseedValue = case
								when SourceLastValue is not null and TargetLastValue is not null then
									case
										when (IncrementValue > 0 and TargetLastValue < SourceLastValue)
											or (IncrementValue < 0 and TargetLastValue > SourceLastValue)
										then SourceLastValue
									end
								when SourceLastValue is not null and TargetLastValue is null then
									case
										when TargetIdentCurrent is null
											or (IncrementValue > 0 and TargetIdentCurrent < SourceLastValue + IncrementValue)
											or (IncrementValue < 0 and TargetIdentCurrent > SourceLastValue + IncrementValue)
										then SourceLastValue + IncrementValue
									end
								when SourceLastValue is null and TargetLastValue is null and SourceIdentCurrent is not null and TargetIdentCurrent is not null then
									case
										when (IncrementValue > 0 and TargetIdentCurrent < SourceIdentCurrent)
											or (IncrementValue < 0 and TargetIdentCurrent > SourceIdentCurrent)
										then SourceIdentCurrent
									end
								when SourceLastValue is null and TargetLastValue is not null and SourceIdentCurrent is not null then
									case
										when case
												when IncrementValue > 0 then iif(TargetLastValue <= TargetMax - IncrementValue and TargetLastValue + IncrementValue < SourceIdentCurrent, 1, 0)
												else iif(TargetLastValue >= TargetMin - IncrementValue and TargetLastValue + IncrementValue > SourceIdentCurrent, 1, 0)
											 end = 1
										then SourceIdentCurrent - IncrementValue
									end
							  end
		where HasTargetIdentity = 1
			and ExhaustedWarning = 0;
	end
	else
	begin
		update #IdentState
			set ReseedValue = case
								when SourceLastValue is not null then SourceLastValue
								when SourceIdentCurrent is not null and SourceIdentCurrent <> SourceSeed then SourceIdentCurrent
							  end;
	end;

	insert into #Script (PartName, Definition)
		select	'Identity Reseed',
				N'dbcc checkident(N''' + replace(QuotedName, N'''', N'''''') + N''', reseed, ' + cast(ReseedValue as nvarchar(40)) + N') with no_infomsgs;'
		from #IdentState
		where ReseedValue is not null
		order by Ordinal;

	if @PlanMode in (1, 2)
	begin
		select	@PlanJson = isnull((
										select	Ordinal, PartName, Definition
										from #Script
										order by Ordinal
										for json path
									), N'[]');
		if @PlanMode = 1
			select	Ordinal, PartName, Definition
			from #Script
			order by Ordinal;
		return;
	end;

	if not exists (select 1 from #Script)
		return;

	declare	@SQL nvarchar(max), @PartName varchar(40);
	declare cSteps cursor local static forward_only read_only for
		select	PartName, Definition
		from #Script
		order by Ordinal;
	open cSteps;
	fetch next from cSteps into @PartName, @SQL;
	while @@fetch_status = 0
	begin
		begin try
			exec @TargetExec @SQL;
		end try
		begin catch
			if @IsContinue = 1 and xact_state() <> -1
				print N'Warning [z.usp_CopyTableIdentity - ' + @PartName + N']: ' + z.fn_GetFullErrorMessage();
			else
				throw;
		end catch;
		fetch next from cSteps into @PartName, @SQL;
	end;
	close cSteps;
	deallocate cSteps;
end
go
