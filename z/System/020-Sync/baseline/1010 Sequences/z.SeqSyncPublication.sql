/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/baseline/1010%20Sequences/z.SeqSyncPublication.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/docs/reference/z.SeqSyncPublication.md

Allocates positive int identifiers for z.SyncPublication.PublicationID.
*/
if object_id('z.SeqSyncPublication') is null
begin
	create sequence z.SeqSyncPublication as int start with 1 increment by 1 minvalue 1 maxvalue 2147483647 no cycle;
end
go
