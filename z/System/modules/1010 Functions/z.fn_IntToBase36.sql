/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/modules/1010%20Functions/z.fn_IntToBase36.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/docs/reference/functions.md#zfn_inttobase36

Encodes a nonnegative int as lowercase base 36, with optional six-character zero padding.
*/
create or alter function z.fn_IntToBase36
(
	@Number int,
	@IsFixedLength bit
)
returns varchar(6)
as
begin
	if @Number is null or @Number < 0 or @IsFixedLength is null
		return null;

	declare	@Digits varchar(36) = '0123456789abcdefghijklmnopqrstuvwxyz', @Result varchar(6) = '';
	while @Number > 0 or @Result = ''
	begin
		set @Result = substring(@Digits, @Number % 36 + 1, 1) + @Result;
		set @Number = @Number / 36;
	end

	return iif(@IsFixedLength = 1, right('000000' + @Result, 6), @Result);
end
go
