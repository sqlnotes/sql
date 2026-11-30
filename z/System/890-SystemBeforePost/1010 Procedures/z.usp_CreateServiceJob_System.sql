/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/890-SystemBeforePost/1010%20Procedures/z.usp_CreateServiceJob_System.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/docs/reference/procedures.md#zusp_createservicejob_system

Creates or reconciles the hourly general-maintenance service job for System.
*/
create or alter procedure z.usp_CreateServiceJob_System
as
begin
	set nocount, xact_abort on;
	exec z.usp_CreateServiceJob
		@Name = N'General Hourly Maintenance',
		@Command = N'exec z.usp_GeneralHourlyMaintenance',
		@IntradayFrequency = 'hour',
		@IntradayInterval = 1;
end;
