/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/modules/1070%20Procedures/z.usp_SetLargeValueOutOfRow.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/docs/reference/procedures.md#zusp_setlargevalueoutofrow

Enables out-of-row large-value storage for one named table or all eligible tables in the current database.
*/
create or alter procedure z.usp_SetLargeValueOutOfRow
(
	@FullTableName nvarchar(517) = null
)
as
begin
	set nocount on;
	declare	@FullObjectName nvarchar(517), @ObjectID int;

	if @FullTableName is not null
	begin
		if parsename(@FullTableName, 2) is null or parsename(@FullTableName, 3) is not null or parsename(@FullTableName, 4) is not null
			return;
		select	@ObjectID = object_id(@FullTableName, N'U');
	end

	declare cTables cursor local static for
		select	quotename(schema_name(schema_id)) + '.' + quotename(name)
		from sys.tables t
		where exists(select * from sys.columns c where t.object_id = c.object_id and c.max_length = -1)
			and t.large_value_types_out_of_row = 0
			and (@FullTableName is null or t.object_id = @ObjectID);
	open cTables
	fetch next from cTables into @FullObjectName
	while @@fetch_status = 0
	begin
		exec sys.sp_tableoption @TableNamePattern = @FullObjectName, @OptionName = 'large value types out of row', @OptionValue = 'on';
		fetch next from cTables into @FullObjectName
	end
	close cTables
	deallocate cTables
end


