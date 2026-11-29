/*
Script Name : Get-SessionInputBuffer
Category    : diagnostics
Purpose     : The last batch every user session sent, including idle sessions holding an open transaction, with who it is blocking.
Author      : Peter Whyte (https://sqldba.blog)
Requires    : VIEW SERVER STATE (without it, only your own session's input buffer is returned)
*/
-- SAFE:ReadOnly
-- IMPACT:Low
SET NOCOUNT ON;
SET QUOTED_IDENTIFIER ON;

-- Get-ActiveRequests and Get-OpenTransactions only have SQL text for a session with a running
-- request. A sleeping session that left a transaction open has none, and it is usually the
-- head blocker. sys.dm_exec_input_buffer still holds the last batch it sent. For a stored
-- procedure called as an RPC (input_type RPC Event) it holds the procedure name, and for a
-- parameterised statement the parameter declarations, but never the values passed.
-- Requires SQL Server 2016 or later (2014 SP2).
SELECT
    s.session_id,
    s.status AS session_status,
    s.login_name,
    s.host_name,
    s.program_name,
    DB_NAME(s.database_id) AS database_name,
    s.open_transaction_count,
    (SELECT COUNT(*) FROM sys.dm_exec_requests b WHERE b.blocking_session_id = s.session_id) AS sessions_blocked,
    NULLIF(r.blocking_session_id, 0) AS blocked_by,
    r.wait_type,
    s.last_request_start_time,
    s.last_request_end_time,
    CASE WHEN r.session_id IS NULL
         THEN DATEDIFF(SECOND, s.last_request_end_time, GETDATE())
    END AS idle_sec,
    ib.event_type AS input_type,
    LEFT(ib.event_info, 2000) AS input_buffer
FROM sys.dm_exec_sessions s
LEFT JOIN sys.dm_exec_requests r ON r.session_id = s.session_id
OUTER APPLY sys.dm_exec_input_buffer(s.session_id, NULL) ib
WHERE s.is_user_process = 1
  AND s.session_id <> @@SPID
ORDER BY sessions_blocked DESC, s.open_transaction_count DESC, s.last_request_end_time;
