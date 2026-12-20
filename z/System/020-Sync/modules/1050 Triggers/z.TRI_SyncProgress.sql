/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/modules/1050%20Triggers/z.TRI_SyncProgress.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/docs/reference/z.TRI_SyncProgress.md

Records successful non-empty Sync runs in z.SyncHistory and updates SyncHistoryID.
*/
create or alter trigger z.TRI_SyncProgress on z.SyncProgress
after insert, update
as
begin
	set nocount, xact_abort on;
	if trigger_nestlevel(object_id('z.TRI_SyncProgress')) > 1 or not exists (select 1 from inserted)
		return;

	declare @Inserted table (ConfigID int not null, SyncHistoryID bigint not null);
	insert into z.SyncHistory
	(
		ConfigID, Param3, Param4, Param5, Param6, TotalRows, BatchCount,
		StartDate, EndDate, SourceSessionID, TargetSessionID, HostName, ApplicationName, LoginName
	)
	output inserted.ConfigID, inserted.SyncHistoryID into @Inserted (ConfigID, SyncHistoryID)
		select	i.ConfigID, i.Param3, i.Param4, i.Param5, i.Param6, i.TotalRows, isnull(i.BatchCount, 0),
				i.StartDate, i.EndDate, i.SourceSessionID, i.TargetSessionID, i.HostName, i.ApplicationName, i.LoginName
		from inserted i
			left join deleted d on d.ConfigID = i.ConfigID
		where i.EndDate is not null
			and i.CurrentError is null
			and i.TotalRows > 0
			and i.SyncHistoryID is null
			and (d.ConfigID is null or d.EndDate is null);

	if @@rowcount > 0
		update p
			set SyncHistoryID = h.SyncHistoryID
		from @Inserted h
			inner loop join z.SyncProgress p on p.ConfigID = h.ConfigID;
end
go
