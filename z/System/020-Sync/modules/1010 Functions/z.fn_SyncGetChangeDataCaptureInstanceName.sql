create or alter function z.fn_SyncGetChangeDataCaptureInstanceName
(
	@TableName nvarchar(256)
)
returns nvarchar(256)
as
begin
	declare @ObjectName sysname = parsename(@TableName, 1);
	if @ObjectName is null
		return null;
	return N'SchemaZSync_' + isnull(parsename(@TableName, 2), N'dbo') + N'_' + @ObjectName;
end
go
