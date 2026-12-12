/*
Script Name : Get-BlockedProcessReports
Category    : traces
Purpose     : Decodes every blocked process report captured by the BlockedProcessReport
              Extended Events session, newest first: when, which database, the blocked
              session, the blocker, how long it waited and the SQL on both sides.
Author      : Peter Whyte (https://sqldba.blog/dba-scripts-blocked-process-report/)
Requires    : VIEW SERVER STATE
Notes       : Run Create-BlockedProcessReportSession first. Blocking that lasts keeps
              reporting, once per threshold interval, so one incident is several rows with
              a rising wait_time_ms. The highest is the closest to the full wait.
*/
-- SAFE:ReadOnly
-- IMPACT:Low
SET NOCOUNT ON;
SET QUOTED_IDENTIFIER ON;

/* ── Configuration ───────────────────────────────────────────────────────── */
DECLARE @SessionName NVARCHAR(128) = N'BlockedProcessReport';
DECLARE @FilePath NVARCHAR(400) = N'';
    /* Blank = the file the session writes to, or the instance LOG folder if the session
       has been dropped. Set it to read files elsewhere, e.g. N'D:\SQLTrace\BlockedProcessReport*.xel' */
/* ─────────────────────────────────────────────────────────────────────────── */

IF @FilePath = N''
    SELECT @FilePath = CONVERT(NVARCHAR(400), f.value)
    FROM sys.server_event_sessions AS ses
    INNER JOIN sys.server_event_session_targets AS st
        ON st.event_session_id = ses.event_session_id AND st.name = 'event_file'
    INNER JOIN sys.server_event_session_fields AS f
        ON f.event_session_id = ses.event_session_id AND f.object_id = st.target_id AND f.name = 'filename'
    WHERE ses.name = @SessionName;

IF @FilePath = N''
BEGIN
    DECLARE @ErrorLog NVARCHAR(260) = CAST(SERVERPROPERTY('ErrorLogFileName') AS NVARCHAR(260));
    SET @FilePath = LEFT(@ErrorLog, LEN(@ErrorLog) - CHARINDEX(N'\', REVERSE(@ErrorLog)))
        + N'\' + @SessionName + N'.xel';
END;

/* Rollover files are named <session>_0_<number>.xel, so read them all */
IF @FilePath NOT LIKE N'%*%'
    SET @FilePath = REPLACE(@FilePath, N'.xel', N'*.xel');

DECLARE @UtcOffsetMinutes INT = DATEDIFF(MINUTE, GETUTCDATE(), GETDATE());

BEGIN TRY
    SELECT
        DATEADD(MINUTE, @UtcOffsetMinutes, e.x.value('(/event/@timestamp)[1]', 'datetime2(0)')) AS report_time,
        e.x.value('(/event/data[@name="database_name"]/value)[1]', 'nvarchar(128)') AS database_name,
        r.n.value('(blocked-process/process/@spid)[1]', 'int') AS blocked_spid,
        r.n.value('(blocking-process/process/@spid)[1]', 'int') AS blocking_spid,
        r.n.value('(blocked-process/process/@waittime)[1]', 'bigint') AS wait_time_ms,
        LTRIM(RTRIM(REPLACE(REPLACE(
            r.n.value('(blocked-process/process/inputbuf)[1]', 'nvarchar(4000)'),
            CHAR(13), ' '), CHAR(10), ' '))) AS blocked_statement,
        LTRIM(RTRIM(REPLACE(REPLACE(
            r.n.value('(blocking-process/process/inputbuf)[1]', 'nvarchar(4000)'),
            CHAR(13), ' '), CHAR(10), ' '))) AS blocking_statement,
        r.n.value('(blocking-process/process/@status)[1]', 'varchar(30)') AS blocking_status,
        r.n.value('(blocked-process/process/@lockMode)[1]', 'varchar(10)') AS lock_mode,
        r.n.value('(blocked-process/process/@waitresource)[1]', 'nvarchar(200)') AS wait_resource
    FROM (
        SELECT CAST(event_data AS XML) AS x
        FROM sys.fn_xe_file_target_read_file(@FilePath, NULL, NULL, NULL)
        WHERE object_name = N'blocked_process_report'
    ) AS e
    CROSS APPLY e.x.nodes('/event/data[@name="blocked_process"]/value/blocked-process-report') AS r(n)
    ORDER BY report_time DESC, wait_time_ms DESC;
END TRY
BEGIN CATCH
    PRINT 'Could not read ' + @FilePath;
    PRINT 'Check the session exists (Create-BlockedProcessReportSession) or set @FilePath.';
    THROW;
END CATCH;
