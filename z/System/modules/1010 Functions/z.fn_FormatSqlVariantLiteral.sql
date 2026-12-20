/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/modules/1010%20Functions/z.fn_FormatSqlVariantLiteral.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/docs/reference/functions.md#zfn_formatsqlvariantliteral

Formats a sql_variant value into a lossless, type-preserving T-SQL literal expression.
*/
create or alter function z.fn_FormatSqlVariantLiteral
(
	@Value sql_variant
)
returns nvarchar(max)
as
begin
	if @Value is null
		return N'null';

	declare	@BaseType nvarchar(128) = lower(cast(sql_variant_property(@Value, 'BaseType') as nvarchar(128))),
			@Precision int = cast(sql_variant_property(@Value, 'Precision') as int),
			@Scale int = cast(sql_variant_property(@Value, 'Scale') as int),
			@MaxLength int = cast(sql_variant_property(@Value, 'MaxLength') as int);

	return case @BaseType
		when N'bit' then iif(cast(@Value as bit) = 1, N'cast(1 as bit)', N'cast(0 as bit)')
		when N'tinyint' then N'cast(' + cast(cast(@Value as tinyint) as nvarchar(20)) + N' as tinyint)'
		when N'smallint' then N'cast(' + cast(cast(@Value as smallint) as nvarchar(20)) + N' as smallint)'
		when N'int' then N'cast(' + cast(cast(@Value as int) as nvarchar(20)) + N' as int)'
		when N'bigint' then N'cast(' + cast(cast(@Value as bigint) as nvarchar(30)) + N' as bigint)'
		when N'decimal' then N'cast(' + cast(@Value as nvarchar(60)) + N' as decimal(' + cast(@Precision as nvarchar(10)) + N',' + cast(@Scale as nvarchar(10)) + N'))'
		when N'numeric' then N'cast(' + cast(@Value as nvarchar(60)) + N' as numeric(' + cast(@Precision as nvarchar(10)) + N',' + cast(@Scale as nvarchar(10)) + N'))'
		when N'money' then N'cast(' + convert(nvarchar(40), cast(@Value as money), 2) + N' as money)'
		when N'smallmoney' then N'cast(' + convert(nvarchar(40), cast(@Value as smallmoney), 2) + N' as smallmoney)'
		when N'float' then N'cast(' + convert(nvarchar(40), cast(@Value as float), 3) + N' as float)'
		when N'real' then N'cast(' + convert(nvarchar(40), cast(@Value as real), 3) + N' as real)'
		when N'date' then N'convert(date, ''' + convert(nvarchar(20), cast(@Value as date), 23) + N''', 23)'
		when N'datetime' then N'convert(datetime, ''' + convert(nvarchar(30), cast(@Value as datetime), 126) + N''', 126)'
		when N'smalldatetime' then N'convert(smalldatetime, ''' + convert(nvarchar(30), cast(@Value as smalldatetime), 126) + N''', 126)'
		when N'datetime2' then N'convert(datetime2(' + cast(@Scale as nvarchar(10)) + N'), ''' + convert(nvarchar(40), cast(@Value as datetime2(7)), 126) + N''', 126)'
		when N'datetimeoffset' then N'convert(datetimeoffset(' + cast(@Scale as nvarchar(10)) + N'), ''' + convert(nvarchar(50), cast(@Value as datetimeoffset(7)), 121) + N''', 121)'
		when N'time' then N'convert(time(' + cast(@Scale as nvarchar(10)) + N'), ''' + convert(nvarchar(30), cast(@Value as time(7)), 121) + N''', 121)'
		when N'uniqueidentifier' then N'cast(''' + convert(nvarchar(36), cast(@Value as uniqueidentifier)) + N''' as uniqueidentifier)'
		when N'binary' then N'cast(' + convert(nvarchar(max), cast(@Value as varbinary(max)), 1) + N' as binary(' + cast(iif(@MaxLength > 0, @MaxLength, 1) as nvarchar(10)) + N'))'
		when N'varbinary' then N'cast(' + convert(nvarchar(max), cast(@Value as varbinary(max)), 1) + N' as varbinary(' + cast(iif(@MaxLength > 0, @MaxLength, 1) as nvarchar(10)) + N'))'
		when N'nvarchar' then N'N''' + replace(cast(@Value as nvarchar(max)), N'''', N'''''') + N''''
		when N'nchar' then N'cast(N''' + replace(cast(@Value as nvarchar(max)), N'''', N'''''') + N''' as nchar(' + cast(iif(@MaxLength > 0, @MaxLength / 2, 1) as nvarchar(10)) + N'))'
		when N'varchar' then N'''' + replace(cast(@Value as nvarchar(max)), N'''', N'''''') + N''''
		when N'char' then N'cast(''' + replace(cast(@Value as nvarchar(max)), N'''', N'''''') + N''' as char(' + cast(iif(@MaxLength > 0, @MaxLength, 1) as nvarchar(10)) + N'))'
		else N'N''' + replace(cast(@Value as nvarchar(max)), N'''', N'''''') + N''''
	end;
end
go
