/*
Script Name : Get-RollbackProgress
Category    : performance
Purpose     : Sessions rolling back a transaction (KILLED/ROLLBACK or a normal rollback), with percent complete, time left and log still to undo.
Author      : Peter Whyte (https://sqldba.blog)
Requires    : VIEW SERVER STATE
Notes       : percent_complete and estimated_completion_time stay NULL or 0 until the engine has a figure, which can take a minute or two.
              Rows appear only while the rollback is running; no rows means nothing is rolling back.
*/
-- SAFE:ReadOnly
-- IMPACT:Low
SET NOCOUNT ON;
SET QUOTED_IDENTIFIER ON;

SELECT
    r.session_id,
    s.login_name,
    s.host_name,
    r.command,
    r.status,
    DB_NAME(r.database_id) AS database_name,
    r.percent_complete,
    DATEADD(MILLISECOND, r.estimated_completion_time, GETDATE()) AS estimated_finish_time,
    CAST(r.estimated_completion_time / 60000.0 AS DECIMAL(12,1)) AS estimated_minutes_left,
    DATEDIFF(SECOND, r.start_time, GETDATE()) AS request_age_sec,
    r.wait_type,
    r.wait_time AS wait_ms,
    r.blocking_session_id,
    CAST(dt.database_transaction_log_bytes_used / 1024.0 / 1024.0 AS DECIMAL(12,2)) AS log_written_mb,
    CAST(dt.database_transaction_log_bytes_reserved / 1024.0 / 1024.0 AS DECIMAL(12,2)) AS log_reserved_for_undo_mb
FROM sys.dm_exec_requests AS r
JOIN sys.dm_exec_sessions AS s ON s.session_id = r.session_id
OUTER APPLY (
    SELECT
        SUM(d.database_transaction_log_bytes_used) AS database_transaction_log_bytes_used,
        SUM(d.database_transaction_log_bytes_reserved) AS database_transaction_log_bytes_reserved
    FROM sys.dm_tran_session_transactions AS st
    JOIN sys.dm_tran_database_transactions AS d ON d.transaction_id = st.transaction_id
    WHERE st.session_id = r.session_id
) AS dt
WHERE r.command LIKE '%ROLLBACK%'
   OR r.status LIKE '%rollback%'
ORDER BY r.estimated_completion_time DESC;
