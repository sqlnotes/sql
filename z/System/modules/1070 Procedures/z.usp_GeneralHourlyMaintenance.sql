/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/modules/1070%20Procedures/z.usp_GeneralHourlyMaintenance.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/docs/reference/procedures.md#zusp_generalhourlymaintenance

Runs all schema-z hourly general-maintenance procedures through z.usp_ExecuteProcedures.
*/
create or alter procedure z.usp_GeneralHourlyMaintenance
as
begin
	set nocount, xact_abort on;
	exec z.usp_ExecuteProcedures @SchemaNames = N'z', @ProcedureNames = N'usp!_GeneralHourlyMaintenance%', @ExcludedProcedureNames = N'usp!_GeneralHourlyMaintenance';
end;
