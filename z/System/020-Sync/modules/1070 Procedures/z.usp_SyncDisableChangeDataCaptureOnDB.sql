/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/modules/1070%20Procedures/z.usp_SyncDisableChangeDataCaptureOnDB.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/docs/reference/z.usp_SyncDisableChangeDataCaptureOnDB.md

Stops Change Data Capture jobs and disables CDC on a database.
*/
create or alter procedure z.usp_SyncDisableChangeDataCaptureOnDB
(
	@DatabaseName nvarchar(128) = null,
	@SQL nvarchar(max) = null output,
	@ExecuteSQL bit = 1
)
as
begin
	set nocount, xact_abort on;
	declare @IsAmazonRDS bit = z.fn_IsAmazonRDS();
	select @SQL = N'declare @CurrentDatabase sysname = db_name();
	if exists (select 1 from sys.databases where database_id = db_id() and is_cdc_enabled = 1)
	begin
		if ' + cast(@IsAmazonRDS as nvarchar(1)) + N' = 1 and object_id(N''msdb.dbo.rds_cdc_disable_db'') is not null
			exec msdb.dbo.rds_cdc_disable_db @CurrentDatabase;
		else
		begin
			begin try
				exec sys.sp_cdc_stop_job @job_type = N''capture'';
			end try
			begin catch
			end catch;
			declare @Attempt int = 1;
			while @Attempt <= 5
			begin
				begin try
					exec sys.sp_cdc_disable_db;
					break;
				end try
				begin catch
					if error_number() <> 22831 or @Attempt = 5
						throw;
					select @Attempt += 1;
					waitfor delay ''00:00:01'';
				end catch;
			end;
		end;
	end;';
	if @ExecuteSQL = 1
		exec z.usp_SyncExecuteSQL @DatabaseName = @DatabaseName, @Query = @SQL;
end
go
