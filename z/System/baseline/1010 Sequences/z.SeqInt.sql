/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/baseline/1010%20Sequences/z.SeqInt.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/docs/reference/catalog.md#zseqint

Allocates positive int identifiers without cycling.
*/
if object_id('z.SeqInt') is null
begin
	create sequence z.SeqInt as int start with 1 increment by 1 minvalue 1 maxvalue 2147483647 no cycle;
end
