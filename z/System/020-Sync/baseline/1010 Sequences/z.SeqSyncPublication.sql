if object_id('z.SeqSyncPublication') is null
begin
	create sequence z.SeqSyncPublication as int start with 1 increment by 1 minvalue 1 maxvalue 2147483647 no cycle;
end
go
