/*
Script Name : Remove-XeSession
Category    : traces
Purpose     : Lists DBA-created Extended Events sessions (running and stopped) with the DDL to
              stop and drop each. Generates only; .xel files on disk are not deleted.
Author      : Peter Whyte (https://sqldba.blog/dba-scripts-remove-xe-session/)
Requires    : VIEW SERVER STATE
*/
-- SAFE:ReadOnly
-- IMPACT:Low
SET NOCOUNT ON;

SELECT
    ses.name AS session_name,
    IIF(dm.name IS NULL, 'STOPPED', 'RUNNING') AS session_status,
    dm.create_time AS started_at,
    DATEDIFF(HOUR, dm.create_time, GETDATE()) AS running_hours,
    ses.startup_state AS auto_start_on_restart,
    COALESCE(CAST(tgt.target_data AS XML).value('(EventFileTarget/File/@name)[1]', 'nvarchar(500)'),
             CONVERT(nvarchar(500), f.value)) AS output_file,
    CONCAT('IF EXISTS (SELECT 1 FROM sys.dm_xe_sessions WHERE name = ', QUOTENAME(ses.name, ''''), ') ',
           'ALTER EVENT SESSION ', QUOTENAME(ses.name), ' ON SERVER STATE = STOP; ',
           'DROP EVENT SESSION ', QUOTENAME(ses.name), ' ON SERVER;') AS remove_cmd
FROM sys.server_event_sessions AS ses
LEFT JOIN sys.dm_xe_sessions AS dm ON dm.name = ses.name
LEFT JOIN sys.dm_xe_session_targets AS tgt
    ON tgt.event_session_address = dm.address AND tgt.target_name = 'event_file'
LEFT JOIN sys.server_event_session_targets AS st
    ON st.event_session_id = ses.event_session_id AND st.name = 'event_file'
LEFT JOIN sys.server_event_session_fields AS f
    ON f.event_session_id = ses.event_session_id AND f.object_id = st.target_id AND f.name = 'filename'
WHERE ses.name NOT IN ('system_health', 'telemetry_xevents', 'hkenginexesession',
                       'AlwaysOn_health', 'sp_server_diagnostics session')
ORDER BY session_status, ses.name;
