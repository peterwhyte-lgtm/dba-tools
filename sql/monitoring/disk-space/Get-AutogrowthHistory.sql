/*
Script Name : Get-AutogrowthHistory
Category    : monitoring
Purpose     : Reads autogrowth events from the SQL Server default trace: which file grew,
              when, by how much and how long it took.
Author      : Peter Whyte (https://sqldba.blog/dba-scripts-get-autogrowth-history/)
Requires    : VIEW SERVER STATE, ALTER TRACE (to read trace files)
HealthCheck : Yes
Notes       : The default trace keeps 5 rollover files of 20 MB, so history depth depends on
              how busy the instance is, not on elapsed time.
              EventClass 92 = Data File Autogrow, 93 = Log File Autogrow.
              DatabaseName comes from the trace, because database ids are reused.
              tempdb is included on purpose; master, model and msdb are excluded.
*/
-- SAFE:ReadOnly
-- IMPACT:Low
SET NOCOUNT ON;
SET QUOTED_IDENTIFIER ON;

DECLARE @tracepath NVARCHAR(256);

SELECT @tracepath = path
FROM   sys.traces
WHERE  is_default = 1;

IF @tracepath IS NULL
BEGIN
    SELECT 'Default trace is not running or has been disabled.' AS note;
    RETURN;
END

/* sys.traces.path names the current rollover file (log_64.trc). Stripping the
   _nn suffix reads every file still on disk, which is the whole retained window. */
IF CHARINDEX('_', REVERSE(@tracepath)) > 0
    SET @tracepath = LEFT(@tracepath, LEN(@tracepath) - CHARINDEX('_', REVERSE(@tracepath))) + N'.trc';

SELECT
    e.DatabaseName                                  AS database_name,
    e.FileName                                      AS file_name,
    CASE e.EventClass
        WHEN 92 THEN 'Data File Autogrow'
        WHEN 93 THEN 'Log File Autogrow'
    END                                             AS event_type,
    e.StartTime                                     AS grew_at,
    CAST(e.IntegerData * 8.0 / 1024 AS DECIMAL(10,2)) AS growth_mb,
    CAST(e.Duration / 1000.0 AS DECIMAL(10,1))      AS duration_ms,
    DATENAME(WEEKDAY, e.StartTime)                  AS day_of_week,
    DATEPART(HOUR,    e.StartTime)                  AS hour_of_day
FROM   sys.fn_trace_gettable(@tracepath, DEFAULT) AS e
WHERE  e.EventClass IN (92, 93)
  AND  e.DatabaseID NOT IN (1, 3, 4)   /* master, model, msdb out; tempdb stays in */
ORDER BY e.StartTime DESC;
