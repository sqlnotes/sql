create or alter procedure z.usp_SyncExecuteSQL @ServerName sysname, @DatabaseName sysname, @Query nvarchar(max)
as
begin
	declare @Proc nvarchar(500), @Ret int
	if @DatabaseName is null
	begin
		exec @Ret = sys.sp_executesql @Query
		return @Ret
	end
	select @Proc = isnull(quotename(@ServerName)+'.', '') + quotename(@DatabaseName) + N'.sys.sp_executesql'
	exec @Ret = @Proc @Query
	return @Ret
end

go
