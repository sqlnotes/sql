/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/modules/1020%20Views/z.v_SyncPublication.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/docs/reference/z.v_SyncPublication.md

Joins Sync publication metadata, endpoints, config counts, and lock-based running status.
*/
create or alter view z.v_SyncPublication
as
select	pub.PublicationID, pub.Name, pub.Description,
		pub.SourceConnectionID, sc.Name SourceConnectionName, sc.DatabaseName SourceDatabaseName,
		pub.SourceTransactionIsolationLevel,
		pub.TargetConnectionID, tc.Name TargetConnectionName, tc.DatabaseName TargetDatabaseName,
		pub.MaxInitializationTasks, pub.MaxIncrementalTasks, pub.SyncIntervalInSecond,
		pub.IsActive & sc.IsActive & tc.IsActive IsActive,
		isnull(cfg.ConfigCount, 0) ConfigCount,
		iif(pub.IsActive & sc.IsActive & tc.IsActive = 1, isnull(cfg.ActiveConfigCount, 0), 0) ActiveConfigCount,
		pubLock.IsPublicationRunning,
		isnull(cfg.RunningConfigCount, 0) RunningConfigCount,
		cast(iif(pubLock.IsPublicationRunning = 1 or isnull(cfg.RunningConfigCount, 0) > 0, 1, 0) as bit) IsRunning
from z.SyncPublication pub
	inner join z.SyncConnection sc on sc.ConnectionID = pub.SourceConnectionID
	inner join z.SyncConnection tc on tc.ConnectionID = pub.TargetConnectionID
	cross apply (
					select	cast(
									case
										when applock_mode('public', N'1-z.SyncPublication:' + cast(pub.PublicationID as nvarchar(20)), 'Session') <> 'NoLock' then 1
										when applock_test('public', N'1-z.SyncPublication:' + cast(pub.PublicationID as nvarchar(20)), 'Exclusive', 'Session') <> 1 then 1
										when @@trancount > 0 then iif(applock_mode('public', N'1-z.SyncPublication:' + cast(pub.PublicationID as nvarchar(20)), 'Transaction') <> 'NoLock', 1, 0)
										else 0
									end as bit
								) IsPublicationRunning
				) pubLock
	outer apply (
					select	count(*) ConfigCount,
							isnull(sum(iif(c.IsActive = 1, 1, 0)), 0) ActiveConfigCount,
							isnull(sum(case
											when applock_mode('public', N'1-z.Sync:' + cast(c.ConfigID as nvarchar(20)), 'Session') <> 'NoLock' then 1
											when applock_test('public', N'1-z.Sync:' + cast(c.ConfigID as nvarchar(20)), 'Exclusive', 'Session') <> 1 then 1
											when @@trancount > 0 then iif(applock_mode('public', N'1-z.Sync:' + cast(c.ConfigID as nvarchar(20)), 'Transaction') <> 'NoLock', 1, 0)
											else 0
										end), 0) RunningConfigCount
					from z.SyncConfig c
					where c.PublicationID = pub.PublicationID
				) cfg;
go
