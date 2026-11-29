create or alter function z.fn_GetSyncRange(@Name varchar(128))
returns table
as
return  (
			select p.ConfigID, p.Param1, p.Param2, p.Param3, p.Param4, e.LastError Error
			from z.SyncProgress p
				inner join z.SyncConfig c on p.ConfigID = c.ConfigID
				left join z.SyncError e on e.ConfigID = p.ConfigID and e.ResolvedDate is null and e.LastErrorDate >= p.StartDate
			where c.Name = @Name
		)

go
