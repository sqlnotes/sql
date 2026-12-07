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
