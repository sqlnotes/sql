/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/modules/1020%20Views/z.v_SyncProgress.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/docs/reference/z.v_SyncProgress.md

Joins Sync progress, config, publication, connection, filter, derived status, effective IsActive, and throughput metrics.
*/
create or alter view z.v_SyncProgress
as
select	c.ConfigID, c.Name, c.PublicationID, pub.Name PublicationName, f.Name FilterName,
		sc.Name SourceConnectionName, tc.Name TargetConnectionName,
		c.BatchSize, c.InitDeltaIntervalInSecond, pub.SyncIntervalInSecond,
		c.IsActive & pub.IsActive & sc.IsActive & tc.IsActive IsActive,
		case
			when p.ConfigID is null then 'NotStarted'
			when p.EndDate is null then 'Running'
			when p.CurrentError is not null then 'Failed'
			else 'Succeeded'
		end Status,
		isnull(p.IsInitializationCompleted, 0) IsInitializationCompleted,
		p.TotalRows, p.BatchCount,
		case when d.DurationMs > 0 then cast(p.TotalRows * 1000.0 / d.DurationMs as decimal(18, 2)) end RowsPerSecond,
		case when d.DurationMs >= 0 and p.BatchCount > 0 then cast(d.DurationMs / (p.BatchCount * 1000.0) as decimal(18, 3)) end SecondPerBatch,
		p.StartDate, p.EndDate,
		case when d.DurationMs >= 0 then d.DurationMs / 1000 end DurationInSecond,
		p.SyncHistoryID,
		p.FirstErrorDate, p.CurrentErrorDate, p.CurrentError, p.LastError, p.ErrorCount,
		c.Param1, c.Param2, p.Param3, p.Param4, p.Param5, p.Param6,
		p.SourceSessionID, p.TargetSessionID, p.HostName, p.ApplicationName, p.LoginName
from z.SyncConfig c
	inner join z.SyncFilter f on f.FilterID = c.FilterID
	inner join z.SyncPublication pub on pub.PublicationID = c.PublicationID
	inner join z.SyncConnection sc on sc.ConnectionID = pub.SourceConnectionID
	inner join z.SyncConnection tc on tc.ConnectionID = pub.TargetConnectionID
	left join z.SyncProgress p on p.ConfigID = c.ConfigID
	cross apply (select datediff_big(millisecond, p.StartDate, isnull(p.EndDate, sysdatetime())) DurationMs) d;
go
