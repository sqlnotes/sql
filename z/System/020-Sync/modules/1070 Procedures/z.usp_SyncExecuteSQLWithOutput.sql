create or alter procedure z.usp_SyncExecuteSQLWithOutput
(
	@DatabaseName sysname = null,
	@Query nvarchar(max),
	@Output1 nvarchar(max) = null output,
	@Output2 nvarchar(max) = null output
)
as
begin
	set nocount on;
	declare	@Proc nvarchar(300), @Ret int;
	if @DatabaseName is null
	begin
		exec @Ret = sys.sp_executesql @Query, N'@Output1 nvarchar(max) output, @Output2 nvarchar(max) output', @Output1 output, @Output2 output;
		return @Ret;
	end;
	select @Proc = quotename(@DatabaseName) + N'.sys.sp_executesql';
	exec @Ret = @Proc @Query, N'@Output1 nvarchar(max) output, @Output2 nvarchar(max) output', @Output1 output, @Output2 output;
	return @Ret;
end
go
