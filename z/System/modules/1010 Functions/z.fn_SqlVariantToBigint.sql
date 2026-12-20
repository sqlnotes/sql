/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/modules/1010%20Functions/z.fn_SqlVariantToBigint.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/docs/reference/z.fn_SqlVariantToBigint.md

Safely converts a sql_variant value to bigint for numeric, string, and up to 8-byte binary inputs.
*/
create or alter function z.fn_SqlVariantToBigint(@Value sql_variant)
returns bigint
as
begin
	return case
		when sql_variant_property(@Value, 'BaseType') in (N'bigint', N'int', N'smallint', N'tinyint', N'bit', N'decimal', N'numeric', N'money', N'smallmoney', N'float', N'real', N'varchar', N'nvarchar', N'char', N'nchar')
			or (sql_variant_property(@Value, 'BaseType') in (N'binary', N'varbinary') and datalength(@Value) <= 8)
		then try_cast(@Value as bigint)
	end;
end
go
