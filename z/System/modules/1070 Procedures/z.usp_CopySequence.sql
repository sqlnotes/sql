/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/modules/1070%20Procedures/z.usp_CopySequence.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/docs/reference/schema-copy.md#cross-database-metadata-copy-primitives

Scripts or copies sequence objects from a source database to a target database using
idempotent creation checks and optional current-value synchronization via ALTER SEQUENCE
RESTART WITH.
*/
create or alter procedure z.usp_CopySequence
(
	@SourceDatabaseName nvarchar(max) = null,
	@TargetDatabaseName nvarchar(max) = null,
	@SchemaName nvarchar(258) = null,
	@SequenceName nvarchar(258) = null,
	@SyncCurrentValue bit = 1,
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
			@ShouldSyncVal bit = isnull(@SyncCurrentValue, 1),
			@CleanSchema nvarchar(258) = nullif(trim(@SchemaName), N''),
			@CleanSequence nvarchar(258) = nullif(trim(@SequenceName), N'');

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

	create table #Seqs(
						SchemaName nvarchar(128) not null, SeqName nvarchar(128) not null, TypeSpec nvarchar(300) not null,
						StartVal decimal(38, 0) not null, IncVal decimal(38, 0) not null, MinVal decimal(38, 0) not null,
						MaxVal decimal(38, 0) not null, CurVal decimal(38, 0) not null, LastUsedVal decimal(38, 0),
						IsCycling bit not null, IsCached bit not null, CacheSize int
					);
	create table #Script (Ordinal int identity(1, 1) not null primary key, PartName varchar(40) not null, Definition nvarchar(max) not null);

	declare	@MetaSQL nvarchar(max) = N'
declare	@UnquotedSchema nvarchar(128) = iif(left(@CleanSchema, 1) = N''['' and right(@CleanSchema, 1) = N'']'', parsename(@CleanSchema, 1), null),
		@UnquotedSeq nvarchar(128) = iif(left(@CleanSequence, 1) = N''['' and right(@CleanSequence, 1) = N'']'', parsename(@CleanSequence, 1), null);

insert into #Seqs(
					SchemaName, SeqName, TypeSpec, StartVal, IncVal, MinVal,
					MaxVal, CurVal, LastUsedVal, IsCycling, IsCached, CacheSize
				)
	select	s.name,
			sq.name,
			case
				when t.is_user_defined = 1 then quotename(schema_name(t.schema_id)) + N''.'' + quotename(t.name)
				when t.name in (N''decimal'', N''numeric'') then t.name + N''('' + convert(nvarchar(10), sq.precision) + N'',0)''
				else t.name
			end,
			convert(decimal(38, 0), sq.start_value),
			convert(decimal(38, 0), sq.increment),
			convert(decimal(38, 0), sq.minimum_value),
			convert(decimal(38, 0), sq.maximum_value),
			convert(decimal(38, 0), sq.current_value),
			convert(decimal(38, 0), sq.last_used_value),
			sq.is_cycling,
			sq.is_cached,
			sq.cache_size
	from sys.sequences sq
		inner join sys.schemas s on s.schema_id = sq.schema_id
		inner join sys.types t on t.user_type_id = sq.user_type_id
	where sq.is_ms_shipped = 0
		and (@SkipSchemaZ = 0 or s.name <> N''z'')
		and (@CleanSchema is null or s.name = isnull(@UnquotedSchema, @CleanSchema))
		and (@CleanSequence is null or sq.name = isnull(@UnquotedSeq, @CleanSequence))
	order by s.name, sq.name;';

	exec @SourceExec	@MetaSQL,
						N'@CleanSchema nvarchar(258), @CleanSequence nvarchar(258), @SkipSchemaZ bit',
						@CleanSchema = @CleanSchema,
						@CleanSequence = @CleanSequence,
						@SkipSchemaZ = @SkipSchemaZ;

	insert into #Script (PartName, Definition)
		select	'Sequence',
				N'if object_id(N''' + replace(quotename(SchemaName) + N'.' + quotename(SeqName), N'''', N'''''') + N''', N''SO'') is null create sequence '
				+ quotename(SchemaName) + N'.' + quotename(SeqName)
				+ N' as ' + TypeSpec
				+ N' start with ' + cast(case when StartVal < MinVal then MinVal when StartVal > MaxVal then MaxVal else StartVal end as nvarchar(40))
				+ N' increment by ' + cast(IncVal as nvarchar(40))
				+ N' minvalue ' + cast(MinVal as nvarchar(40))
				+ N' maxvalue ' + cast(MaxVal as nvarchar(40))
				+ iif(IsCycling = 1, N' cycle', N' no cycle')
				+ case
					when IsCached = 0 then N' no cache'
					when CacheSize is not null then N' cache ' + cast(CacheSize as nvarchar(20))
					else N' cache'
				  end + N';'
		from #Seqs
		order by SchemaName, SeqName;

	if @ShouldSyncVal = 1
		insert into #Script (PartName, Definition)
			select	'Sequence Restart',
					N'if object_id(N''' + replace(quotename(SchemaName) + N'.' + quotename(SeqName), N'''', N'''''') + N''', N''SO'') is not null begin '
					+ case
						when LastUsedVal is not null
							and IsCycling = 0
							and case when IncVal > 0 then iif(CurVal > MaxVal - IncVal, 1, 0) else iif(CurVal < MinVal - IncVal, 1, 0) end = 1
						then
							N'alter sequence ' + quotename(SchemaName) + N'.' + quotename(SeqName)
							+ N' restart with ' + cast(CurVal as nvarchar(40))
							+ N'; declare @__zSeqExhausted ' + TypeSpec
							+ N'; select @__zSeqExhausted = next value for ' + quotename(SchemaName) + N'.' + quotename(SeqName) + N';'
						else
							N'alter sequence ' + quotename(SchemaName) + N'.' + quotename(SeqName)
							+ N' restart with '
							+ cast(
									case
										when LastUsedVal is null then CurVal
										when IncVal > 0 then iif(CurVal <= MaxVal - IncVal, CurVal + IncVal, MinVal)
										else iif(CurVal >= MinVal - IncVal, CurVal + IncVal, MaxVal)
									end as nvarchar(40)
								) + N';'
					  end + N' end;'
			from #Seqs
			order by SchemaName, SeqName;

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
				print N'Warning [z.usp_CopySequence - ' + @PartName + N']: ' + z.fn_GetFullErrorMessage();
			else
				throw;
		end catch;
		fetch next from cSteps into @PartName, @SQL;
	end;
	close cSteps;
	deallocate cSteps;
end
go
