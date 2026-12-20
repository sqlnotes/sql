/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/versions/0.0.1/z.SyncConfig.InitDeltaIntervalInSecond.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/docs/reference/z.SyncConfig.md

Adds the InitDeltaIntervalInSecond column to z.SyncConfig for periodic interleaved deltas during initialization.
*/
if col_length(N'z.SyncConfig', N'InitDeltaIntervalInSecond') is null
	alter table z.SyncConfig add InitDeltaIntervalInSecond int not null constraint DF_z_SyncConfig_InitDeltaIntervalInSecond default ((0)) with values constraint CK_z_SyncConfig_InitDeltaIntervalInSecond check (InitDeltaIntervalInSecond >= 0);
go
