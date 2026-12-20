/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/modules/1070%20Procedures/z.usp_SyncEnableChangeDataCaptureOnDB.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/020-Sync/docs/reference/z.usp_SyncEnableChangeDataCaptureOnDB.md

Enables Change Data Capture on a database (including Amazon RDS) and configures capture and cleanup jobs.
*/
create or alter procedure z.usp_SyncEnableChangeDataCaptureOnDB
(
	@DatabaseName nvarchar(128) = null,
	@RetentionDays int = 15,
	@SQL nvarchar(max) = null output,
	@ExecuteSQL bit = 1
)
as
begin
	set nocount, xact_abort on;
	declare	@RetentionMinutes int = isnull(@RetentionDays, 15) * 1440,
			@IsAmazonRDS bit = z.fn_IsAmazonRDS();
	if @RetentionMinutes <= 0
		throw 50000, '@RetentionDays must be greater than 0.', 1;
	select @SQL = N'declare @CurrentDatabase sysname = db_name();
	if not exists (select 1 from sys.databases where database_id = db_id() and is_cdc_enabled = 1)
	begin
		if ' + cast(@IsAmazonRDS as nvarchar(1)) + N' = 1 and object_id(N''msdb.dbo.rds_cdc_enable_db'') is not null
			exec msdb.dbo.rds_cdc_enable_db @CurrentDatabase;
		else
			exec sys.sp_cdc_enable_db;
	end;
	if object_id(N''dbo.sysarticles'') is not null
	begin
		if exists (select 1 from dbo.sysarticles)
			return;
	end;
	declare @LockResult int = -1;
	begin try
		exec @LockResult = sys.sp_getapplock @Resource = N''CheckCDCJob'', @LockMode = ''Exclusive'', @LockOwner = ''Session'', @LockTimeout = -1;
		if @LockResult < 0
			throw 50000, ''Failed to acquire CheckCDCJob applock.'', 1;
		declare	@MaxTrans int = 1000, @MaxScans int = 10000, @Continuous int = 1, @PullingInterval bigint = 1,
				@Retention bigint = ' + cast(@RetentionMinutes as nvarchar(20)) + N', @Threshold bigint = 1500;

		create table #1 (JobID uniqueidentifier, JobType nvarchar(20), JobName nvarchar(500), MaxTrans int, MaxScans int, Continuous int, PullingInterval bigint, Retention bigint, Threshold bigint);
		insert into #1
			exec sys.sp_cdc_help_jobs;

		if not exists (select 1 from #1 where JobType = N''capture'')
			exec sys.sp_cdc_add_job @job_type = N''capture'', @start_job = 1, @continuous = @Continuous, @pollinginterval = @PullingInterval, @maxtrans = @MaxTrans, @maxscans = @MaxScans;
		if not exists (select 1 from #1 where JobType = N''cleanup'')
			exec sys.sp_cdc_add_job @job_type = N''cleanup'', @retention = @Retention, @threshold = @Threshold;

		delete #1;
		insert into #1
			exec sys.sp_cdc_help_jobs;
		if exists (select 1 from #1 where JobType = N''capture'' and (MaxTrans <> @MaxTrans or MaxScans <> @MaxScans or Continuous <> @Continuous or PullingInterval <> @PullingInterval))
			exec sys.sp_cdc_change_job @job_type = N''capture'', @continuous = @Continuous, @pollinginterval = @PullingInterval, @maxtrans = @MaxTrans, @maxscans = @MaxScans;
		if exists (select 1 from #1 where JobType = N''cleanup'' and (Retention <> @Retention or Threshold <> @Threshold))
			exec sys.sp_cdc_change_job @job_type = N''cleanup'', @retention = @Retention, @threshold = @Threshold;

		exec sys.sp_releaseapplock @Resource = N''CheckCDCJob'', @LockOwner = ''Session'';
	end try
	begin catch
		if @LockResult >= 0
		begin try
			exec sys.sp_releaseapplock @Resource = N''CheckCDCJob'', @LockOwner = ''Session'';
		end try
		begin catch
		end catch;
		throw;
	end catch;';
	if @ExecuteSQL = 1
		exec z.usp_SyncExecuteSQL @DatabaseName = @DatabaseName, @Query = @SQL;
end
go
