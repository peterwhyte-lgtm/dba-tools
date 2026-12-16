/*
Script Name : Create-BlockedProcessReportSession
Category    : traces
Purpose     : Turns on the blocked process report (only if it is off) and creates an Extended
              Events session that keeps every report in an .xel file. Returns the previous
              threshold so Remove-BlockedProcessReportSession can put it back.
Author      : Peter Whyte (https://sqldba.blog/dba-scripts-blocked-process-report/)
Requires    : ALTER SETTINGS, ALTER ANY EVENT SESSION, VIEW SERVER STATE
Notes       : Changes a server setting: 'blocked process threshold (s)' goes from 0 to
              @ThresholdSeconds. A threshold that is already set is left alone.
              'show advanced options' is put back to what it was.
*/
-- SAFE:CreatesObjects
-- IMPACT:Low
SET NOCOUNT ON;
SET QUOTED_IDENTIFIER ON;

/* ── Configuration: edit these before running ────────────────────────────── */
DECLARE @SessionName NVARCHAR(128) = N'BlockedProcessReport';
DECLARE @ThresholdSeconds INT = 5;
    /* Seconds a session must be blocked before a report is written. 5 is the lowest useful
       value: the lock monitor only wakes every 5 seconds. */
DECLARE @TraceFolder NVARCHAR(260) = N'';
    /* Blank = the instance LOG folder, which the service account can already write to.
       Any other folder must exist and be writable by the SQL Server service account. */
DECLARE @MaxFileMB INT = 20; /* max size per .xel file in MB */
DECLARE @MaxFiles INT = 5; /* number of rollover files; oldest is overwritten first */
/* ─────────────────────────────────────────────────────────────────────────── */

DECLARE @sql NVARCHAR(MAX);
DECLARE @msg NVARCHAR(2000);

IF @ThresholdSeconds < 5 OR @ThresholdSeconds > 86400
BEGIN
    RAISERROR('@ThresholdSeconds must be between 5 and 86400. Nothing was changed.', 16, 1);
    RETURN;
END;

/* RECONFIGURE applies every pending sp_configure change, not only this one. Stop if
   somebody else has one waiting, so this script never activates it by accident. */
DECLARE @Pending NVARCHAR(1000) = N'';
SELECT @Pending = @Pending + name + N'; '
FROM sys.configurations
WHERE CAST(value AS BIGINT) <> CAST(value_in_use AS BIGINT)
  AND is_dynamic = 1
  /* min server memory set to 0 always reports 16 in use: the default, not a pending change */
  AND NOT (name = N'min server memory (MB)' AND CAST(value AS BIGINT) = 0);

IF @Pending <> N''
BEGIN
    SET @msg = N'Pending sp_configure changes would be applied by RECONFIGURE: ' + @Pending
        + N'Resolve them first. Nothing was changed.';
    RAISERROR(@msg, 16, 1);
    RETURN;
END;

/* Record the two settings before touching either */
DECLARE @ShowAdvancedBefore INT;
DECLARE @ThresholdBefore INT;
SELECT @ShowAdvancedBefore = CAST(value_in_use AS INT)
FROM sys.configurations WHERE name = N'show advanced options';
SELECT @ThresholdBefore = CAST(value_in_use AS INT)
FROM sys.configurations WHERE name = N'blocked process threshold (s)';

/* Set the threshold only if the report is off */
IF @ThresholdBefore = 0
BEGIN
    IF @ShowAdvancedBefore = 0
    BEGIN
        EXEC sp_configure 'show advanced options', 1;
        RECONFIGURE;
    END;

    EXEC sp_configure 'blocked process threshold (s)', @ThresholdSeconds;
    RECONFIGURE;

    IF @ShowAdvancedBefore = 0
    BEGIN
        EXEC sp_configure 'show advanced options', 0;
        RECONFIGURE;
    END;
END;

DECLARE @ThresholdNow INT;
SELECT @ThresholdNow = CAST(value_in_use AS INT)
FROM sys.configurations WHERE name = N'blocked process threshold (s)';

/* Output file: the instance LOG folder unless a folder was given */
IF @TraceFolder = N''
BEGIN
    DECLARE @ErrorLog NVARCHAR(260) = CAST(SERVERPROPERTY('ErrorLogFileName') AS NVARCHAR(260));
    SET @TraceFolder = LEFT(@ErrorLog, LEN(@ErrorLog) - CHARINDEX(N'\', REVERSE(@ErrorLog)));
END;

DECLARE @FilePathRaw NVARCHAR(400) = @TraceFolder + N'\' + @SessionName + N'.xel';
DECLARE @FilePathEsc NVARCHAR(800) = REPLACE(@FilePathRaw, N'''', N'''''');

IF EXISTS (SELECT 1 FROM sys.server_event_sessions WHERE name = @SessionName)
BEGIN
    /* STOP only if running: stopping a stopped session raises Msg 25704 */
    IF EXISTS (SELECT 1 FROM sys.dm_xe_sessions WHERE name = @SessionName)
    BEGIN
        SET @sql = N'ALTER EVENT SESSION ' + QUOTENAME(@SessionName) + N' ON SERVER STATE = STOP;';
        EXEC sp_executesql @sql;
    END;
    SET @sql = N'DROP EVENT SESSION ' + QUOTENAME(@SessionName) + N' ON SERVER;';
    EXEC sp_executesql @sql;
    PRINT 'Existing session ' + @SessionName + ' stopped and dropped. Its .xel files were kept.';
END;

/* STARTUP_STATE = ON: the threshold survives a restart, so the session does too */
SET @sql = N'
CREATE EVENT SESSION ' + QUOTENAME(@SessionName) + N' ON SERVER
ADD EVENT sqlserver.blocked_process_report
ADD TARGET package0.event_file (
    SET filename = N''' + @FilePathEsc + N''',
        max_file_size = ' + CAST(@MaxFileMB AS NVARCHAR(10)) + N',
        max_rollover_files = ' + CAST(@MaxFiles AS NVARCHAR(10)) + N'
)
WITH (
    MAX_DISPATCH_LATENCY = 5 SECONDS,
    STARTUP_STATE = ON
);
ALTER EVENT SESSION ' + QUOTENAME(@SessionName) + N' ON SERVER STATE = START;';

BEGIN TRY
    EXEC sp_executesql @sql;

    SELECT
        @SessionName AS session_name,
        'RUNNING' AS status,
        @FilePathRaw AS output_file,
        @MaxFileMB * @MaxFiles AS total_capacity_mb,
        @ThresholdBefore AS threshold_before_seconds,
        @ThresholdNow AS threshold_now_seconds,
        CASE WHEN @ThresholdBefore = 0 THEN 'Yes' ELSE 'No, it was already set' END AS threshold_changed,
        @ShowAdvancedBefore AS show_advanced_options,
        CASE WHEN @ThresholdBefore = 0
             THEN 'Remove-BlockedProcessReportSession with @RestoreThresholdSeconds = 0'
             ELSE 'Remove-BlockedProcessReportSession: @RestoreThresholdSeconds = '
                  + CAST(@ThresholdBefore AS VARCHAR(10)) + ' keeps the threshold, 0 turns it off'
        END AS to_undo;

    PRINT 'Session ' + @SessionName + ' created and started.';
    PRINT 'Output file : ' + @FilePathRaw;
    PRINT 'Read it     : Get-BlockedProcessReports.sql';
END TRY
BEGIN CATCH
    PRINT 'ERROR creating session: ' + ERROR_MESSAGE();
    PRINT 'The threshold is now ' + CAST(@ThresholdNow AS VARCHAR(10)) + ' and was '
        + CAST(@ThresholdBefore AS VARCHAR(10)) + ' before this script ran.';
    THROW;
END CATCH;
