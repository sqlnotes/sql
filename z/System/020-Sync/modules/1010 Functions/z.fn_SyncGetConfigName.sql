/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/modules/1010%20Functions/z.fn_SyncGetConfigName.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/docs/reference/z.fn_SyncGetConfigName.md

Builds the standard Pub<PublicationID>-<Schema>-<Table> Sync config name.
*/
create or alter function z.fn_SyncGetConfigName(@PublicationID int, @TableName nvarchar(520))
returns nvarchar(300)
as
begin
	declare @ObjectName sysname = parsename(@TableName, 1);
	if @ObjectName is null
		return null;
	return N'Pub' + isnull(cast(@PublicationID as nvarchar(20)), N'') + N'-' + isnull(parsename(@TableName, 2), N'dbo') + N'-' + @ObjectName;
end
go
