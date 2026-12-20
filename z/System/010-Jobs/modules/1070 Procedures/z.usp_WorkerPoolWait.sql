/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/010-Jobs/modules/1070%20Procedures/z.usp_WorkerPoolWait.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/010-Jobs/docs/reference/z.usp_WorkerPoolWait.md

Waits for all temporary SQL Server Agent worker jobs for an action across all groups to finish, clears CONTEXT_INFO, and cleans up.
*/
create or alter procedure z.usp_WorkerPoolWait
(
	@ActionID uniqueidentifier
)
as
begin
	set nocount, xact_abort on;
	if @@trancount > 0 or @@options & 2 = 2
		throw 50000, 'Waiting on a worker pool requires no transaction and implicit transactions off.', 1;
	if @ActionID is null
	begin
		set context_info 0x;
		throw 50000, '@ActionID must not be null.', 1;
	end;

	declare	@ActionHex char(32) = lower(convert(char(32), convert(binary(16), @ActionID), 2)),
			@ActionJobPrefix nvarchar(320),
			@ActionJobPrefixLen int,
			@IdleChecks int = 0;

	select	@ActionJobPrefix = N'z_' + quotename(db_name(), '(') + N'_WorkerPool_' + @ActionHex + N'_';
	select	@ActionJobPrefixLen = datalength(@ActionJobPrefix) / 2;

	begin try
		if exists (
					select	1
					from msdb.dbo.sysjobs j
					where left(j.name collate Latin1_General_100_BIN2, @ActionJobPrefixLen) = @ActionJobPrefix collate Latin1_General_100_BIN2
				)
		begin
			waitfor delay '00:00:01.000';

			while 1 = 1
			begin
				if not exists (
								select	1
								from msdb.dbo.sysjobs j
								where left(j.name collate Latin1_General_100_BIN2, @ActionJobPrefixLen) = @ActionJobPrefix collate Latin1_General_100_BIN2
							)
					break;

				if exists (
							select	1
							from msdb.dbo.sysjobs j
							where left(j.name collate Latin1_General_100_BIN2, @ActionJobPrefixLen) = @ActionJobPrefix collate Latin1_General_100_BIN2
								and z.fn_IsSQLJobRunning(j.job_id) = 1
						)
					select	@IdleChecks = 0;
				else
				begin
					select	@IdleChecks += 1;
					if @IdleChecks >= 3
						break;
				end;

				waitfor delay '00:00:01';
			end;
		end;

		set context_info 0x;
		exec z.usp_WorkerPoolCleanup @ActionID = @ActionID;
	end try
	begin catch
		if @@trancount > 0
			rollback;
		set context_info 0x;
		begin try
			exec z.usp_WorkerPoolCleanup @ActionID = @ActionID;
		end try
		begin catch
			if @@trancount > 0
				rollback;
		end catch;
		throw;
	end catch;
end;
