/*
Script Name : Remove-BlockedProcessReportSession
Category    : traces
Purpose     : Stops and drops the BlockedProcessReport Extended Events session and puts
              'blocked process threshold (s)' back to @RestoreThresholdSeconds (0 = off,
              the SQL Server default).
Author      : Peter Whyte (https://sqldba.blog/dba-scripts-blocked-process-report/)
Requires    : ALTER SETTINGS, ALTER ANY EVENT SESSION, VIEW SERVER STATE
Notes       : Changes a server setting. Set @RestoreThresholdSeconds to the
              threshold_before_seconds value Create-BlockedProcessReportSession returned.
              'show advanced options' is put back to what it was. The .xel files are kept.
*/
-- SAFE:CreatesObjects
-- IMPACT:Low
SET NOCOUNT ON;
SET QUOTED_IDENTIFIER ON;

/* ── Configuration: edit these before running ────────────────────────────── */
DECLARE @SessionName NVARCHAR(128) = N'BlockedProcessReport';
DECLARE @RestoreThresholdSeconds INT = 0;
    /* 0 = off, the SQL Server default. If the threshold was already set before
       Create-BlockedProcessReportSession ran, put that value here. */
/* ─────────────────────────────────────────────────────────────────────────── */

DECLARE @sql NVARCHAR(MAX);
DECLARE @msg NVARCHAR(2000);

IF @RestoreThresholdSeconds < 0 OR @RestoreThresholdSeconds > 86400
BEGIN
    RAISERROR('@RestoreThresholdSeconds must be between 0 and 86400. Nothing was changed.', 16, 1);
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

/* 1. Stop and drop the session */
DECLARE @SessionDropped VARCHAR(30) = 'No, it did not exist';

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
    SET @SessionDropped = 'Yes';
END;

/* 2. Put the threshold back, only if it differs */
DECLARE @ShowAdvancedBefore INT;
DECLARE @ThresholdBefore INT;
SELECT @ShowAdvancedBefore = CAST(value_in_use AS INT)
FROM sys.configurations WHERE name = N'show advanced options';
SELECT @ThresholdBefore = CAST(value_in_use AS INT)
FROM sys.configurations WHERE name = N'blocked process threshold (s)';

IF @ThresholdBefore <> @RestoreThresholdSeconds
BEGIN
    IF @ShowAdvancedBefore = 0
    BEGIN
        EXEC sp_configure 'show advanced options', 1;
        RECONFIGURE;
    END;

    EXEC sp_configure 'blocked process threshold (s)', @RestoreThresholdSeconds;
    RECONFIGURE;

    IF @ShowAdvancedBefore = 0
    BEGIN
        EXEC sp_configure 'show advanced options', 0;
        RECONFIGURE;
    END;
END;

SELECT
    @SessionName AS session_name,
    @SessionDropped AS session_dropped,
    @ThresholdBefore AS threshold_before_seconds,
    CAST(c.value_in_use AS INT) AS threshold_now_seconds,
    @ShowAdvancedBefore AS show_advanced_options,
    'The .xel files are still on disk: delete them once you have what you need' AS files_note
FROM sys.configurations AS c
WHERE c.name = N'blocked process threshold (s)';
