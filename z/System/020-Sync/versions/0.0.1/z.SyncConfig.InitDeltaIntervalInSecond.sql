if col_length(N'z.SyncConfig', N'InitDeltaIntervalInSecond') is null
	alter table z.SyncConfig add InitDeltaIntervalInSecond int not null constraint DF_z_SyncConfig_InitDeltaIntervalInSecond default ((0)) with values constraint CK_z_SyncConfig_InitDeltaIntervalInSecond check (InitDeltaIntervalInSecond >= 0);
go
