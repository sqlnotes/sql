create or alter function z.fn_SyncGetConfigName(@PublicationID int, @TableName nvarchar(256))
returns nvarchar(300)
as
begin
	declare @ObjectName sysname = parsename(@TableName, 1);
	if @ObjectName is null
		return null;
	return N'Pub' + isnull(cast(@PublicationID as nvarchar(20)), N'') + N'-' + isnull(parsename(@TableName, 2), N'dbo') + N'-' + @ObjectName;
end
go
