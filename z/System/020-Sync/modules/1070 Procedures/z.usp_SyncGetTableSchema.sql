/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/modules/1070%20Procedures/z.usp_SyncGetTableSchema.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/docs/reference/z.usp_SyncGetTableSchema.md

Reads column and leading rowstore index metadata for a same-instance table.
*/
create or alter procedure z.usp_SyncGetTableSchema
(
	@DatabaseName nvarchar(128) = null,
	@TableName nvarchar(520)
)
as
begin
	set nocount on;
	if nullif(trim(@TableName), N'') is null
		throw 50000, 'Table name is required.', 1;

	declare @TableLiteral nvarchar(max) = N'N''' + replace(@TableName, N'''', N'''''') + N'''';
	declare @SQL nvarchar(max) = N'
			select	cast(c.object_id as int) ObjectID,
				object_schema_name(c.object_id) SchemaName,
				object_name(c.object_id) ObjectName,
				c.name ColumnName, cast(c.column_id as int) ColumnID,
				cast(isnull(ic.key_ordinal, 0) as int) PrimaryKeyOrder,
				c.max_length DataLength,
				case when isnull(type_name(c.system_type_id), type_name(c.user_type_id)) = ''timestamp'' then ''binary(8)'' else isnull(type_name(c.system_type_id), type_name(c.user_type_id)) end +
				case
					when isnull(type_name(c.system_type_id), type_name(c.user_type_id)) in (''binary'', ''char'') then ''('' + cast(c.max_length as varchar(20)) + '')''
					when isnull(type_name(c.system_type_id), type_name(c.user_type_id)) in (''nchar'') then ''('' + cast(c.max_length / 2 as varchar(20)) + '')''
					when isnull(type_name(c.system_type_id), type_name(c.user_type_id)) in (''datetime2'', ''datetimeoffset'', ''time'') then ''('' + cast(c.scale as varchar(20)) + '')''
					when isnull(type_name(c.system_type_id), type_name(c.user_type_id)) in (''decimal'', ''numeric'') then ''('' + cast(c.precision as varchar(20)) + '','' + cast(c.scale as varchar(20)) + '')''
					when isnull(type_name(c.system_type_id), type_name(c.user_type_id)) in (''varchar'') then ''('' + case when c.max_length = -1 then ''max'' else cast(c.max_length as varchar(20)) end + '')''
					when isnull(type_name(c.system_type_id), type_name(c.user_type_id)) in (''nvarchar'') then ''('' + case when c.max_length = -1 then ''max'' else cast(c.max_length / 2 as varchar(20)) end + '')''
					when isnull(type_name(c.system_type_id), type_name(c.user_type_id)) in (''varbinary'') then ''('' + case when c.max_length = -1 then ''max'' else cast(c.max_length as varchar(20)) end + '')''
					else ''''
				end DataType,
				cast(c.is_nullable as bit) IsNullable,
				cast(case when c.is_identity = 1 or c.is_computed = 1 or isnull(type_name(c.system_type_id), type_name(c.user_type_id)) = ''timestamp'' then 1 else 0 end as bit) ReadOnly,
				c.collation_name CollationName,
				cast(c.is_identity as bit) IsIdentity,
				cast(c.is_computed as bit) IsComputed,
				cc.definition + case when cc.is_persisted = 1 then '' persisted'' else '''' end ComputedColumnDefinition,
				cast(case when c.system_type_id = type_id(N''timestamp'') then 1 else 0 end as bit) IsTimestamp,
				type_name(c.system_type_id) SystemType,
				type_name(c.user_type_id) UserType,
				c.max_length MaxLength,
				type_name(c.user_type_id) +
				case
					when type_name(c.user_type_id) in (''binary'', ''char'') then ''('' + cast(c.max_length as varchar(20)) + '')''
					when type_name(c.user_type_id) in (''nchar'') then ''('' + cast(c.max_length / 2 as varchar(20)) + '')''
					when type_name(c.user_type_id) in (''datetime2'', ''datetimeoffset'', ''time'') then ''('' + cast(c.scale as varchar(20)) + '')''
					when type_name(c.user_type_id) in (''decimal'', ''numeric'') then ''('' + cast(c.precision as varchar(20)) + '','' + cast(c.scale as varchar(20)) + '')''
					when type_name(c.user_type_id) in (''varchar'') then ''('' + case when c.max_length = -1 then ''max'' else cast(c.max_length as varchar(20)) end + '')''
					when type_name(c.user_type_id) in (''nvarchar'') then ''('' + case when c.max_length = -1 then ''max'' else cast(c.max_length / 2 as varchar(20)) end + '')''
					when type_name(c.user_type_id) in (''varbinary'') then ''('' + case when c.max_length = -1 then ''max'' else cast(c.max_length as varchar(20)) end + '')''
					else ''''
				end DataTypeByUserType,
				cast(case when ix.LeadingIndexName is not null then 1 else 0 end as bit) IsLeadingIndexKey,
				ix.LeadingIndexName
			from sys.all_columns c
				left outer join sys.indexes i on i.object_id = c.object_id and i.is_primary_key = 1
				left outer join sys.index_columns ic on ic.object_id = c.object_id and ic.index_id = i.index_id and ic.column_id = c.column_id and index_col(' + @TableLiteral + N', ic.index_id, ic.index_column_id) is not null
				left outer join sys.computed_columns cc on cc.object_id = c.object_id and cc.column_id = c.column_id
				outer apply (
					select top (1) li.name LeadingIndexName
					from sys.index_columns lic
						inner join sys.indexes li on li.object_id = lic.object_id and li.index_id = lic.index_id
					where lic.object_id = c.object_id
						and lic.column_id = c.column_id
						and lic.key_ordinal = 1
						and li.type in (1, 2)
						and li.is_disabled = 0
						and li.is_hypothetical = 0
						and li.has_filter = 0
					order by li.type, li.index_id
				) ix
			where c.object_id = object_id(' + @TableLiteral + N');';
	exec z.usp_SyncExecuteSQL @DatabaseName = @DatabaseName, @Query = @SQL;
end
go
