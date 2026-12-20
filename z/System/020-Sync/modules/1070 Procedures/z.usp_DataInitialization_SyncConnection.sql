/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/modules/1070%20Procedures/z.usp_DataInitialization_SyncConnection.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/docs/reference/z.usp_DataInitialization_SyncConnection.md

Seeds the reserved local connection row (ConnectionID = 1) during System post.
*/
create or alter procedure z.usp_DataInitialization_SyncConnection
as
begin
	set nocount, xact_abort on;
	merge z.SyncConnection with (holdlock) as t
	using (values (1, N'local')) s(ConnectionID, Name) on t.ConnectionID = s.ConnectionID
	when not matched then
		insert (ConnectionID, Name)
		values (s.ConnectionID, s.Name);
end
go
