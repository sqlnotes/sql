create or alter view z.v_SyncProgress
as

select c.ConfigID, c.Name, c.PublicationID, c.BatchSize, c.IsActive,
	case
		when f.Name = N'RealTime' then 0
		when f.Name = N'Snapshot' or isnull(p.IsInitializationCompleted, 0) = 0 then 1
		when p.Param2 is null and f.Name in (N'Identity', N'Field', N'Back5MinuteForward1Hour', N'ChangeDataCapture') then 1
		else 0
	end  NeedInitialization,
	p.BatchCount,
	p.TotalRows, TotalRows*1.0/nullif(datediff(second, StartDate, isnull(EndDate, getdate())), 0) RowsPerSecond,  datediff(second, StartDate, isnull(EndDate, getdate()))*1.0/nullif(BatchCount,0) SecondPerBatch,
	p.RowsInBatch, p.StartDate, p.EndDate, datediff_big(second, StartDate, isnull(EndDate, getdate())) DurationInSecond, e.LastError Error,
	p.Param1, p.Param2, p.Param3, p.Param4, p.SourceSessionID, p.TargetSessionID, p.ClientHostName, p.ClientHostID,
	isnull(p.IsInitializationCompleted, 0) IsInitializationCompleted
from z.SyncConfig c
	left join z.SyncProgress p on c.ConfigID = p.ConfigID
	inner join z.SyncFilter f on f.FilterID = c.SyncFilterID
	left join z.SyncError e on e.ConfigID = p.ConfigID and e.ResolvedDate is null and e.LastErrorDate >= p.StartDate

go
