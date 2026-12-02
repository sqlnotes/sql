/*
Author: John Huang
Author blog: https://www.sqlnotes.info/
Repository: https://github.com/sqlnotes/sql
Source: https://github.com/sqlnotes/sql/blob/main/z/System/010-Jobs/modules/1020%20Views/z.v_ServiceJobsWithSchedule.sql
Documentation: https://github.com/sqlnotes/sql/blob/main/z/System/010-Jobs/docs/reference/supporting-objects.md#zv_servicejobswithschedule

Lists attached SQL Agent schedules and their readable descriptions for this database's service jobs.
*/
create or alter view z.v_ServiceJobsWithSchedule
as
select	j.JobID, j.JobName, j.Description, j.IsActive, j.IsExecuting, j.IszServiceJob, j.ServiceName,
		s.schedule_id ScheduleID, d.Description ScheduleDescription
from z.v_ServiceJobs j
	inner join msdb.dbo.sysjobschedules a on a.job_id = j.JobID
	inner join msdb.dbo.sysschedules s on s.schedule_id = a.schedule_id
	outer apply z.fn_FromSQLAgentSchedule(
		s.freq_type, s.freq_interval, s.freq_subday_type, s.freq_subday_interval,
		s.freq_relative_interval, s.freq_recurrence_factor, s.active_start_date,
		s.active_end_date, s.active_start_time, s.active_end_time
	) d
where j.IszServiceJob = 1;
