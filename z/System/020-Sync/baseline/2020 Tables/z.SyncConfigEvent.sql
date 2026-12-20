/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/baseline/2020%20Tables/z.SyncConfigEvent.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/docs/reference/z.SyncConfigEvent.md

Stores optional Sync lifecycle hook scripts across Controller, Source, and Target sides.
*/
if object_id('z.SyncConfigEvent', 'U') is null
begin
	create table z.SyncConfigEvent
	(
		ConfigID int not null,
		ExecutionSide varchar(10) not null,
		EventType varchar(20) not null,
		Script nvarchar(max) not null,
		constraint PK_z_SyncConfigEvent primary key (ConfigID, ExecutionSide, EventType),
		constraint CK_z_SyncConfigEvent_ExecutionSide check (ExecutionSide in ('Controller', 'Source', 'Target')),
		constraint CK_z_SyncConfigEvent_EventType check (EventType in ('PreExecution', 'PreBatch', 'PostBatch', 'PostExecution'))
	);
end
go
