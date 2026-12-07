create or alter procedure z.usp_SyncExecuteSQL
(
	@DatabaseName sysname = null,
	@Query nvarchar(max)
)
as
begin
	set nocount on;
	declare	@Proc nvarchar(300), @Ret int;
	if @DatabaseName is null
	begin
		exec @Ret = sys.sp_executesql @Query;
		return @Ret;
	end;
	select @Proc = quotename(@DatabaseName) + N'.sys.sp_executesql';
	exec @Ret = @Proc @Query;
	return @Ret;
end
go
