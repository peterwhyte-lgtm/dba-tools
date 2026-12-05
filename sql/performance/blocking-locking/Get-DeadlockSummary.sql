/*
Script Name : Get-DeadlockSummary
Category    : performance-troubleshooting
Purpose     : Show recent deadlocks from the system_health event files, with the victim session and the full graph.
Author      : Peter Whyte (https://sqldba.blog/dba-scripts-get-deadlock-summary/)
Requires    : VIEW SERVER PERFORMANCE STATE (SQL Server 2022+) or VIEW SERVER STATE
Notes       : Reads every system_health .xel file, so it can take a minute on a busy instance.
              A new deadlock can take up to 2 minutes to reach the files.
*/
-- SAFE:ReadOnly
-- IMPACT:Low
SET NOCOUNT ON;
SET QUOTED_IDENTIFIER ON;

WITH deadlock_events AS (
    SELECT
        CAST(f.event_data AS XML) AS event_xml
    FROM sys.fn_xe_file_target_read_file('system_health*.xel', NULL, NULL, NULL) AS f
    WHERE f.object_name = 'xml_deadlock_report'
),
deadlocks AS (
    SELECT
        e.event_xml.value('(event/@timestamp)[1]', 'datetime2(3)') AS event_time_utc,
        e.event_xml.query('event/data[@name="xml_report"]/value/deadlock') AS deadlock_graph
    FROM deadlock_events AS e
)
SELECT TOP 50
    DATEADD(MINUTE, DATEDIFF(MINUTE, GETUTCDATE(), GETDATE()), d.event_time_utc) AS event_time_local,
    d.event_time_utc,
    d.deadlock_graph.value('(/deadlock/process-list/process[@id = /deadlock/victim-list/victimProcess/@id]/@spid)[1]', 'int') AS victim_session_id,
    d.deadlock_graph
FROM deadlocks AS d
ORDER BY d.event_time_utc DESC;
