/*
Script Name : Get-CpuUtilizationHistory
Category    : monitoring
Purpose     : CPU use minute by minute for roughly the last four hours, split into SQL Server, other processes and idle.
Author      : Peter Whyte (https://sqldba.blog)
Requires    : VIEW SERVER STATE
*/
-- SAFE:ReadOnly
-- IMPACT:Low
SET NOCOUNT ON;
SET QUOTED_IDENTIFIER ON;

-- The scheduler monitor writes one row a minute into a ring buffer that keeps 256 of them,
-- so this answers "was the CPU high at 3am, and was it us" without any collector installed.
-- other_process_pct is everything on the box that is not this instance: another instance,
-- antivirus, a backup agent. It is derived (100 - idle - SQL), so it can read 1 or 2 points
-- off. The buffer is in memory and starts empty after a restart.
DECLARE @now_ms BIGINT = (SELECT ms_ticks FROM sys.dm_os_sys_info);

SELECT
    DATEADD(MILLISECOND, -1 * CAST(@now_ms - rb.[timestamp] AS INT), GETDATE()) AS sample_time,
    rb.sql_process_pct,
    100 - rb.system_idle_pct - rb.sql_process_pct AS other_process_pct,
    rb.system_idle_pct
FROM (
    SELECT
        x.[timestamp],
        x.record.value('(./Record/SchedulerMonitorEvent/SystemHealth/ProcessUtilization)[1]', 'int') AS sql_process_pct,
        x.record.value('(./Record/SchedulerMonitorEvent/SystemHealth/SystemIdle)[1]', 'int') AS system_idle_pct
    FROM (
        SELECT [timestamp], CONVERT(XML, record) AS record
        FROM sys.dm_os_ring_buffers
        WHERE ring_buffer_type = N'RING_BUFFER_SCHEDULER_MONITOR'
          AND record LIKE N'%<SystemHealth>%'
    ) x
) rb
ORDER BY sample_time DESC;
