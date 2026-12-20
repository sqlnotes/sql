/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/modules/1050%20Triggers/z.TRI_v_SyncProgress.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/docs/reference/z.TRI_v_SyncProgress.md

Routes IsActive updates on z.v_SyncProgress to z.SyncConfig and deletes to z.SyncProgress.
*/
create or alter trigger z.TRI_v_SyncProgress on z.v_SyncProgress
instead of update, delete
as
begin
	set nocount, xact_abort on;
	if not exists (select 1 from inserted) and not exists (select 1 from deleted)
		return;

	if exists (select 1 from inserted)
	begin
		if update(IsActive)
			update c
				set IsActive = i.IsActive
			from inserted i
				inner loop join z.SyncConfig c on c.ConfigID = i.ConfigID;
	end
	else
	begin
		delete p
		from deleted d
			inner loop join z.SyncProgress p on p.ConfigID = d.ConfigID;
	end
end
go
