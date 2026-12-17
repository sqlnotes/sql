/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/modules/1010%20Functions/z.fn_ResolveDatabaseName.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/docs/reference/functions.md#zfn_resolvedatabasename

Resolves a database name parameter to an existing online accessible database name on the
local instance using strict null-only defaulting and bracketed-first resolution.
*/
create or alter function z.fn_ResolveDatabaseName
(
	@DatabaseName nvarchar(max)
)
returns sysname
as
begin
	if @DatabaseName is null
		return db_name();

	declare	@TargetDatabase sysname, @UnquotedDatabaseName nvarchar(max);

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

	return @TargetDatabase;
end
go
