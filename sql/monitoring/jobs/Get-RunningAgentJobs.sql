/*
Script Name : Get-RunningAgentJobs
Category    : monitoring
Purpose     : SQL Agent jobs running right now, how long, which step, and how that compares with the usual duration.
Author      : Peter Whyte (https://sqldba.blog)
Requires    : db_datareader on msdb (or sysadmin); VIEW SERVER STATE for the session_id column
Notes       : Only the current Agent session is read, so rows left behind by an Agent restart are ignored.
              session_id is filled for T-SQL steps only; PowerShell and CmdExec steps show NULL.
*/
-- SAFE:ReadOnly
-- IMPACT:Low
SET NOCOUNT ON;
SET QUOTED_IDENTIFIER ON;

WITH usual AS (
    SELECT
        h.job_id,
        COUNT(*) AS runs_30d,
        AVG(CAST((h.run_duration / 10000) * 3600 + ((h.run_duration / 100) % 100) * 60 + (h.run_duration % 100) AS FLOAT)) AS avg_sec
    FROM msdb.dbo.sysjobhistory AS h
    WHERE h.step_id = 0
      AND h.run_status = 1
      AND h.run_date >= CAST(CONVERT(CHAR(8), DATEADD(DAY, -30, GETDATE()), 112) AS INT)
    GROUP BY h.job_id
)
SELECT
    j.name AS job_name,
    a.start_execution_date AS started_at,
    DATEDIFF(SECOND, a.start_execution_date, GETDATE()) AS running_sec,
    CONCAT(DATEDIFF(SECOND, a.start_execution_date, GETDATE()) / 3600, ':', RIGHT('0' + CAST(DATEDIFF(SECOND, a.start_execution_date, GETDATE()) % 3600 / 60 AS VARCHAR(2)), 2), ':', RIGHT('0' + CAST(DATEDIFF(SECOND, a.start_execution_date, GETDATE()) % 60 AS VARCHAR(2)), 2)) AS running_for,
    /* last_executed_step_id is the last step that finished, so the running step is the next one. */
    ISNULL(a.last_executed_step_id, 0) + 1 AS current_step_id,
    s.step_name AS current_step_name,
    s.subsystem AS step_type,
    NULLIF(CONCAT(CAST(u.avg_sec AS INT) / 3600, ':', RIGHT('0' + CAST(CAST(u.avg_sec AS INT) % 3600 / 60 AS VARCHAR(2)), 2), ':', RIGHT('0' + CAST(CAST(u.avg_sec AS INT) % 60 AS VARCHAR(2)), 2)), '::') AS usual_duration,
    u.runs_30d AS runs_behind_usual,
    CASE
        WHEN u.avg_sec IS NULL THEN 'No history to compare'
        WHEN u.avg_sec = 0 THEN 'Usually instant'
        ELSE CAST(CAST(DATEDIFF(SECOND, a.start_execution_date, GETDATE()) * 100.0 / u.avg_sec AS INT) AS VARCHAR(10)) + '% of usual'
    END AS compared_with_usual,
    ses.session_id,
    ses.status AS session_status,
    ses.reads AS session_reads
FROM msdb.dbo.sysjobactivity AS a
JOIN msdb.dbo.sysjobs AS j ON j.job_id = a.job_id
LEFT JOIN msdb.dbo.sysjobsteps AS s
    ON s.job_id = a.job_id
   AND s.step_id = ISNULL(a.last_executed_step_id, 0) + 1
LEFT JOIN usual AS u ON u.job_id = a.job_id
LEFT JOIN sys.dm_exec_sessions AS ses
    ON ses.program_name LIKE 'SQLAgent - TSQL JobStep (Job ' + CONVERT(VARCHAR(34), CONVERT(VARBINARY(16), a.job_id), 1) + ' : Step %'
WHERE a.session_id = (SELECT MAX(session_id) FROM msdb.dbo.syssessions)
  AND a.start_execution_date IS NOT NULL
  AND a.stop_execution_date IS NULL
ORDER BY running_sec DESC;
