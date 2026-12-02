/* SQL Server Agent job "Holding Pattern - nightly ETL": runs the SSIS master package
   (00_Master.dtsx) every night at 02:00 with dtexec (package deployment model, file system).
   Re-runnable: the job is dropped and recreated. Run with:
     sqlcmd -S localhost -E -C -i sql\agent\create_agent_job.sql
   Start it manually:  EXEC msdb.dbo.sp_start_job N'Holding Pattern - nightly ETL'; */
USE msdb;
GO
DECLARE @job sysname = N'Holding Pattern - nightly ETL',
        @repo nvarchar(260) = N'C:\holding-pattern\holding-pattern';
DECLARE @cmd nvarchar(2000) =
    N'"C:\Program Files\Microsoft SQL Server\160\DTS\Binn\DTExec.exe" /F "' + @repo + N'\etl\ssis\00_Master.dtsx"'
  + N' /SET "\Package.Variables[User::RepoRoot].Properties[Value]";"' + @repo + N'"'
  + N' /Rep E';

IF EXISTS (SELECT 1 FROM dbo.sysjobs WHERE name = @job)
    EXEC dbo.sp_delete_job @job_name = @job, @delete_unused_schedule = 1;

EXEC dbo.sp_add_job @job_name = @job, @enabled = 1,
     @description = N'Incremental ETL of the Holding Pattern BI system: BTS flights, METAR weather, reference dimensions, fact load, mart aggregation, ML scoring and anomaly detection. Run log: dwh.etl.etl_audit_log.',
     @owner_login_name = N'sa';
EXEC dbo.sp_add_jobstep @job_name = @job, @step_name = N'Run SSIS master package',
     @subsystem = N'CmdExec', @command = @cmd,
     @cmdexec_success_code = 0, @on_success_action = 1, @on_fail_action = 2, @retry_attempts = 1, @retry_interval = 5;
EXEC dbo.sp_add_jobschedule @job_name = @job, @name = N'Nightly 02:00',
     @freq_type = 4, @freq_interval = 1, @active_start_time = 020000;
EXEC dbo.sp_add_jobserver @job_name = @job, @server_name = N'(local)';
GO
SELECT j.name, j.enabled, s.name AS schedule_name, s.active_start_time
FROM msdb.dbo.sysjobs j
JOIN msdb.dbo.sysjobschedules js ON js.job_id = j.job_id
JOIN msdb.dbo.sysschedules s ON s.schedule_id = js.schedule_id
WHERE j.name = N'Holding Pattern - nightly ETL';
GO
