/*
Script Name : Get-DatabaseSummary
Category    : monitoring
Purpose     : One row per database: issues, size, last backups and the settings worth a glance.
Author      : Peter Whyte (https://sqldba.blog/dba-scripts-get-database-summary/)
Requires    : VIEW ANY DATABASE, SELECT on msdb.dbo.backupset
*/
-- SAFE:ReadOnly
-- IMPACT:Low
SET NOCOUNT ON;
SET QUOTED_IDENTIFIER ON;

WITH backups AS (
    SELECT
        database_name,
        MAX(CASE WHEN type = 'D' THEN backup_finish_date END) AS last_full,
        -- Copy-only log backups do not truncate the log, so they do not count
        MAX(CASE WHEN type = 'L' AND is_copy_only = 0 THEN backup_finish_date END) AS last_log
    FROM msdb.dbo.backupset
    GROUP BY database_name
),
sizes AS (
    SELECT
        database_id,
        SUM(CASE WHEN type = 0 THEN CAST(size AS BIGINT) ELSE 0 END) * 8 / 1024.0 AS data_mb,
        SUM(CASE WHEN type = 1 THEN CAST(size AS BIGINT) ELSE 0 END) * 8 / 1024.0 AS log_mb
    FROM sys.master_files
    GROUP BY database_id
)
SELECT
    d.name AS database_name,
    CASE WHEN f.crit + f.warn + f.info = '' THEN 'OK'
         ELSE CASE WHEN f.crit <> '' THEN 'CRIT: ' WHEN f.warn <> '' THEN 'WARN: ' ELSE 'INFO: ' END
              + STUFF(f.crit + f.warn + f.info, 1, 2, '')
    END AS issues,
    d.state_desc AS state,
    d.recovery_model_desc AS recovery_model,
    CASE WHEN s.data_mb < 1024 THEN CAST(CAST(s.data_mb AS DECIMAL(18,0)) AS VARCHAR(20)) + ' MB'
         ELSE CAST(CAST(s.data_mb / 1024 AS DECIMAL(18,1)) AS VARCHAR(20)) + ' GB' END AS data_size,
    CASE WHEN s.log_mb < 1024 THEN CAST(CAST(s.log_mb AS DECIMAL(18,0)) AS VARCHAR(20)) + ' MB'
         ELSE CAST(CAST(s.log_mb / 1024 AS DECIMAL(18,1)) AS VARCHAR(20)) + ' GB' END AS log_size,
    CASE WHEN x.full_applies = 0 THEN 'n/a'
         WHEN b.last_full IS NULL THEN 'NO BACKUP'
         WHEN x.full_hours < 48 THEN CAST(x.full_hours AS VARCHAR(10)) + 'h ago'
         ELSE CAST(x.full_hours / 24 AS VARCHAR(10)) + 'd ago'
    END AS last_full_backup,
    CASE WHEN x.log_applies = 0 THEN 'n/a'
         WHEN b.last_log IS NULL THEN 'NO BACKUP'
         WHEN x.log_hours < 48 THEN CAST(x.log_hours AS VARCHAR(10)) + 'h ago'
         ELSE CAST(x.log_hours / 24 AS VARCHAR(10)) + 'd ago'
    END AS last_log_backup,
    CASE WHEN d.database_id IN (1, 2) THEN 'n/a' WHEN d.is_query_store_on = 1 THEN 'ON' ELSE 'off' END AS query_store,
    CASE d.is_encrypted WHEN 1 THEN 'ON' ELSE 'off' END AS tde,
    d.compatibility_level AS compat_level,
    d.page_verify_option_desc AS page_verify,
    CASE d.is_auto_close_on WHEN 1 THEN 'YES' ELSE 'no' END AS auto_close,
    CASE d.is_auto_shrink_on WHEN 1 THEN 'YES' ELSE 'no' END AS auto_shrink,
    CASE d.is_read_only WHEN 1 THEN 'YES' ELSE 'no' END AS read_only,
    ISNULL(SUSER_SNAME(d.owner_sid) COLLATE DATABASE_DEFAULT, 'UNKNOWN') AS owner
FROM sys.databases d
LEFT JOIN sizes s ON s.database_id = d.database_id
LEFT JOIN backups b ON b.database_name = d.name
CROSS APPLY (
    SELECT
        -- tempdb and database snapshots cannot be backed up
        CASE WHEN d.database_id <> 2 AND d.source_database_id IS NULL THEN 1 ELSE 0 END AS full_applies,
        -- Log backups: user databases outside SIMPLE recovery
        CASE WHEN d.database_id > 4 AND d.source_database_id IS NULL AND d.recovery_model_desc <> 'SIMPLE'
             THEN 1 ELSE 0 END AS log_applies,
        -- Backup issues are raised for online databases only; the backup columns still show the gap
        CASE WHEN d.database_id <> 2 AND d.source_database_id IS NULL AND d.state_desc = 'ONLINE'
             THEN 1 ELSE 0 END AS flag_backups,
        DATEDIFF(HOUR, b.last_full, GETDATE()) AS full_hours,
        DATEDIFF(HOUR, b.last_log, GETDATE()) AS log_hours
) x
CROSS APPLY (
    SELECT
        CASE WHEN d.state_desc <> 'ONLINE' THEN ', not online (' + d.state_desc + ')' ELSE '' END AS crit,
          CASE WHEN x.flag_backups = 1 AND b.last_full IS NULL THEN ', no full backup' ELSE '' END
        -- model rarely changes, so its backup age is not checked
        + CASE WHEN x.flag_backups = 1 AND d.database_id <> 3 AND x.full_hours / 24 > 7
               THEN ', full backup ' + CAST(x.full_hours / 24 AS VARCHAR(10)) + 'd old' ELSE '' END
        + CASE WHEN x.flag_backups = 1 AND x.log_applies = 1 AND b.last_log IS NULL THEN ', no log backup' ELSE '' END
        + CASE WHEN x.flag_backups = 1 AND x.log_applies = 1 AND x.log_hours > 24 THEN ', log backup over 24h old' ELSE '' END
        + CASE WHEN d.is_auto_close_on = 1 THEN ', auto close' ELSE '' END
        + CASE WHEN d.is_auto_shrink_on = 1 THEN ', auto shrink' ELSE '' END
        + CASE WHEN d.page_verify_option_desc <> 'CHECKSUM' THEN ', page verify not CHECKSUM' ELSE '' END AS warn,
        CASE WHEN d.log_reuse_wait_desc NOT IN ('NOTHING', 'LOG_BACKUP')
             THEN ', log waiting on ' + d.log_reuse_wait_desc ELSE '' END AS info
) f
ORDER BY
    CASE WHEN f.crit <> '' THEN 1 WHEN f.warn <> '' THEN 2 WHEN f.info <> '' THEN 3 ELSE 4 END,
    d.name;
