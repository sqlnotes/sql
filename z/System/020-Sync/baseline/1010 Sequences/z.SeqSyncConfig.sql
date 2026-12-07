if object_id('z.SeqSyncConfig') is null
begin
	create sequence z.SeqSyncConfig as int start with 1 increment by 1 minvalue 1 maxvalue 2147483647 no cycle;
end
go
