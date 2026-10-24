/*
Script Name : Get-QueryMemoryGrants
Category    : diagnostics
Purpose     : Every query holding or waiting for a memory grant right now, with how much it asked for, got and used, against the semaphore it is queued on.
Author      : Peter Whyte (https://sqldba.blog)
Requires    : VIEW SERVER STATE
*/
-- SAFE:ReadOnly
-- IMPACT:Low
SET NOCOUNT ON;
SET QUOTED_IDENTIFIER ON;

-- The live view behind a RESOURCE_SEMAPHORE wait. Rows with grant_status WAITING are the
-- queries stuck in the queue; the GRANTED rows are what is holding the memory. A big gap
-- between granted_mb and max_used_mb is an over-estimate (usually stale statistics or a bad
-- cardinality guess), and that waste is what pushes the next query into the queue.
-- Small grants go through the small-query semaphore, which reports no target of its own, so
-- its semaphore columns are NULL rather than a misleading 0.
-- No rows means nothing holds a grant at this moment, not that grants are healthy over time:
-- Get-MemoryGrantSpills covers the history from the plan cache.
SELECT
    g.session_id,
    CASE WHEN g.grant_time IS NULL THEN 'WAITING' ELSE 'GRANTED' END AS grant_status,
    CAST(g.wait_time_ms / 1000.0 AS DECIMAL(10,1)) AS wait_sec,
    CAST(g.requested_memory_kb / 1024.0 AS DECIMAL(12,1)) AS requested_mb,
    CAST(g.granted_memory_kb / 1024.0 AS DECIMAL(12,1)) AS granted_mb,
    CAST(g.used_memory_kb / 1024.0 AS DECIMAL(12,1)) AS used_mb,
    CAST(g.max_used_memory_kb / 1024.0 AS DECIMAL(12,1)) AS max_used_mb,
    CAST(g.ideal_memory_kb / 1024.0 AS DECIMAL(12,1)) AS ideal_mb,
    g.dop,
    CAST(g.query_cost AS DECIMAL(18,2)) AS query_cost,
    CASE g.resource_semaphore_id WHEN 0 THEN 'regular' WHEN 1 THEN 'small-query' END AS semaphore,
    g.pool_id,
    CAST(NULLIF(sem.target_memory_kb, 0) / 1024.0 AS DECIMAL(12,1)) AS semaphore_target_mb,
    CASE WHEN sem.target_memory_kb > 0
         THEN CAST(sem.available_memory_kb / 1024.0 AS DECIMAL(12,1))
    END AS semaphore_available_mb,
    sem.waiter_count AS semaphore_waiters,
    s.login_name,
    s.program_name,
    DB_NAME(r.database_id) AS database_name,
    LEFT(CAST(t.text AS NVARCHAR(MAX)), 300) AS sql_text
FROM sys.dm_exec_query_memory_grants g
LEFT JOIN sys.dm_exec_query_resource_semaphores sem
       ON sem.resource_semaphore_id = g.resource_semaphore_id
      AND sem.pool_id = g.pool_id
LEFT JOIN sys.dm_exec_sessions s ON s.session_id = g.session_id
LEFT JOIN sys.dm_exec_requests r ON r.session_id = g.session_id AND r.request_id = g.request_id
OUTER APPLY sys.dm_exec_sql_text(g.sql_handle) t
WHERE g.session_id <> @@SPID
ORDER BY CASE WHEN g.grant_time IS NULL THEN 0 ELSE 1 END, g.requested_memory_kb DESC;
