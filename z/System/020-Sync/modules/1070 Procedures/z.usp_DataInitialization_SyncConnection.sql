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
