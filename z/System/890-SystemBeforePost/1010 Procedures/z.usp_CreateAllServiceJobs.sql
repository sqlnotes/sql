/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/890-SystemBeforePost/1010%20Procedures/z.usp_CreateAllServiceJobs.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/docs/reference/procedures.md#zusp_createallservicejobs

Runs all schema-z service-job creator procedures (usp_CreateServiceJob_*) and removes
orphaned schedules.
*/
create or alter procedure z.usp_CreateAllServiceJobs
as
begin
	set nocount, xact_abort on;
	exec z.usp_ExecuteProcedures @SchemaNames = N'z', @ProcedureNames = N'usp!_CreateServiceJob!_%';
	exec z.usp_RemoveOrphanedSchedule;
end;
