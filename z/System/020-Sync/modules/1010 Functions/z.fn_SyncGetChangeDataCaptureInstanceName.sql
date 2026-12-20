/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/modules/1010%20Functions/z.fn_SyncGetChangeDataCaptureInstanceName.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/docs/reference/z.fn_SyncGetChangeDataCaptureInstanceName.md

Builds the SchemaZSync_<Schema>_<Table> Change Data Capture instance name.
*/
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
