/*
Script Name : Get-DatabaseSummary
Category    : monitoring
Purpose     : One row per database: issues, size, log use, backups, last CHECKDB and the settings worth a glance.
Author      : Peter Whyte (https://sqldba.blog/dba-scripts-get-database-summary/)
Requires    : VIEW ANY DATABASE, VIEW SERVER STATE, SELECT on msdb.dbo.backupset
*/
-- SAFE:ReadOnly
-- IMPACT:Low
SET NOCOUNT ON;
SET QUOTED_IDENTIFIER ON;

DECLARE @server_compat INT = CAST(SERVERPROPERTY('ProductMajorVersion') AS INT) * 10;

-- Used space inside the data files: FILEPROPERTY only answers for the current database,
-- so visit each online database you can access
CREATE TABLE #data_used (database_id INT PRIMARY KEY, used_mb DECIMAL(18,1));
DECLARE @db SYSNAME, @sql NVARCHAR(MAX);
DECLARE dbs CURSOR LOCAL FAST_FORWARD FOR
    SELECT name FROM sys.databases
    WHERE state_desc = 'ONLINE' AND HAS_DBACCESS(name) = 1 AND source_database_id IS NULL;
OPEN dbs;
FETCH NEXT FROM dbs INTO @db;
WHILE @@FETCH_STATUS = 0
BEGIN
    SET @sql = N'USE ' + QUOTENAME(@db) + N';
        INSERT #data_used (database_id, used_mb)
        SELECT DB_ID(), SUM(CAST(FILEPROPERTY(name, ''SpaceUsed'') AS BIGINT)) * 8 / 1024.0
        FROM sys.database_files WHERE type = 0;';
    BEGIN TRY EXEC sys.sp_executesql @sql; END TRY BEGIN CATCH END CATCH;
    FETCH NEXT FROM dbs INTO @db;
END;
CLOSE dbs; DEALLOCATE dbs;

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
        SUM(CASE WHEN type = 1 THEN CAST(size AS BIGINT) ELSE 0 END) * 8 / 1024.0 AS log_mb,
        MAX(CAST(is_percent_growth AS INT)) AS any_pct_growth
    FROM sys.master_files
    GROUP BY database_id
),
log_used AS (
    SELECT RTRIM(instance_name) AS database_name, cntr_value AS log_used_pct
    FROM sys.dm_os_performance_counters
    WHERE counter_name LIKE 'Percent Log Used%'
),
ag AS (
    SELECT drs.database_id, g.name AS ag_name, ars.role_desc
    FROM sys.dm_hadr_database_replica_states drs
    JOIN sys.dm_hadr_availability_replica_states ars ON ars.replica_id = drs.replica_id
    JOIN sys.availability_groups g ON g.group_id = drs.group_id
    WHERE drs.is_local = 1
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
    CASE WHEN du.used_mb IS NULL OR s.data_mb = 0 THEN 'n/a'
         ELSE CASE WHEN s.data_mb - du.used_mb < 1024
                   THEN CAST(CAST(s.data_mb - du.used_mb AS DECIMAL(18,0)) AS VARCHAR(20)) + ' MB'
                   ELSE CAST(CAST((s.data_mb - du.used_mb) / 1024 AS DECIMAL(18,1)) AS VARCHAR(20)) + ' GB' END
              + ' (' + CAST(CAST(100 * (s.data_mb - du.used_mb) / s.data_mb AS DECIMAL(5,0)) AS VARCHAR(10)) + '%)'
    END AS data_free,
    CASE WHEN lu.log_used_pct IS NULL OR d.state_desc <> 'ONLINE' THEN 'n/a' ELSE CAST(lu.log_used_pct AS VARCHAR(10)) + '%' END AS log_used,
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
    CASE WHEN d.database_id = 2 OR x.last_checkdb IS NULL OR d.state_desc <> 'ONLINE' THEN 'n/a'
         WHEN x.last_checkdb < '1901-01-01' THEN 'NEVER'
         WHEN x.checkdb_days < 2 THEN CAST(DATEDIFF(HOUR, x.last_checkdb, GETDATE()) AS VARCHAR(10)) + 'h ago'
         ELSE CAST(x.checkdb_days AS VARCHAR(10)) + 'd ago'
    END AS last_checkdb,
    ISNULL(ag.ag_name + ' (' + ag.role_desc + ')', 'none') AS availability_group,
    CASE WHEN d.database_id IN (1, 2) THEN 'n/a' WHEN d.is_query_store_on = 1 THEN 'ON' ELSE 'off' END AS query_store,
    CASE d.is_encrypted WHEN 1 THEN 'ON' ELSE 'off' END AS tde,
    CASE d.is_read_committed_snapshot_on WHEN 1 THEN 'ON' ELSE 'off' END AS rcsi,
    d.compatibility_level AS compat_level,
    d.page_verify_option_desc AS page_verify,
    CASE d.is_auto_close_on WHEN 1 THEN 'YES' ELSE 'no' END AS auto_close,
    CASE d.is_auto_shrink_on WHEN 1 THEN 'YES' ELSE 'no' END AS auto_shrink,
    CASE WHEN s.any_pct_growth = 1 THEN 'YES' ELSE 'no' END AS percent_growth,
    CASE d.is_read_only WHEN 1 THEN 'YES' ELSE 'no' END AS read_only,
    d.user_access_desc AS user_access,
    CASE d.is_trustworthy_on WHEN 1 THEN 'ON' ELSE 'off' END AS trustworthy,
    d.collation_name AS collation,
    ISNULL(SUSER_SNAME(d.owner_sid) COLLATE DATABASE_DEFAULT, 'UNKNOWN') AS owner
FROM sys.databases d
LEFT JOIN sizes s ON s.database_id = d.database_id
LEFT JOIN backups b ON b.database_name = d.name
LEFT JOIN log_used lu ON lu.database_name = d.name
LEFT JOIN #data_used du ON du.database_id = d.database_id
LEFT JOIN ag ON ag.database_id = d.database_id
CROSS APPLY (
    SELECT
        -- tempdb and database snapshots cannot be backed up
        CASE WHEN d.database_id <> 2 AND d.source_database_id IS NULL THEN 1 ELSE 0 END AS full_applies,
        -- Log backups: user databases outside SIMPLE recovery
        CASE WHEN d.database_id > 4 AND d.source_database_id IS NULL AND d.recovery_model_desc <> 'SIMPLE'
             THEN 1 ELSE 0 END AS log_applies,
        -- Backup and CHECKDB issues are raised for online databases only; their columns still show the gap
        CASE WHEN d.database_id <> 2 AND d.source_database_id IS NULL AND d.state_desc = 'ONLINE'
             THEN 1 ELSE 0 END AS flag_backups,
        DATEDIFF(HOUR, b.last_full, GETDATE()) AS full_hours,
        DATEDIFF(HOUR, b.last_log, GETDATE()) AS log_hours,
        -- 1900-01-01 means never checked; NULL when the database is not online
        CAST(DATABASEPROPERTYEX(d.name, 'LastGoodCheckDbTime') AS DATETIME) AS last_checkdb,
        DATEDIFF(DAY, CAST(DATABASEPROPERTYEX(d.name, 'LastGoodCheckDbTime') AS DATETIME), GETDATE()) AS checkdb_days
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
        + CASE WHEN x.flag_backups = 1 AND x.last_checkdb < '1901-01-01' THEN ', never had a clean CHECKDB'
               WHEN x.flag_backups = 1 AND x.checkdb_days > 7 THEN ', CHECKDB ' + CAST(x.checkdb_days AS VARCHAR(10)) + 'd old' ELSE '' END
        + CASE WHEN lu.log_used_pct >= 90 AND d.database_id <> 2 THEN ', log ' + CAST(lu.log_used_pct AS VARCHAR(10)) + '% full' ELSE '' END
        + CASE WHEN d.user_access_desc <> 'MULTI_USER' THEN ', ' + d.user_access_desc ELSE '' END
        + CASE WHEN d.is_auto_close_on = 1 THEN ', auto close' ELSE '' END
        + CASE WHEN d.is_auto_shrink_on = 1 THEN ', auto shrink' ELSE '' END
        + CASE WHEN d.page_verify_option_desc <> 'CHECKSUM' THEN ', page verify not CHECKSUM' ELSE '' END
        -- msdb ships with TRUSTWORTHY ON; on a user database it is a privilege-escalation path
        + CASE WHEN d.database_id > 4 AND d.is_trustworthy_on = 1 THEN ', trustworthy on' ELSE '' END AS warn,
          CASE WHEN d.log_reuse_wait_desc NOT IN ('NOTHING', 'LOG_BACKUP')
               THEN ', log waiting on ' + d.log_reuse_wait_desc ELSE '' END
        -- master and msdb ship with 10% growth, so only user databases are flagged
        + CASE WHEN d.database_id > 4 AND s.any_pct_growth = 1 THEN ', percent autogrowth' ELSE '' END
        + CASE WHEN d.database_id > 4 AND d.compatibility_level < @server_compat
               THEN ', compat ' + CAST(d.compatibility_level AS VARCHAR(5)) + ' (server ' + CAST(@server_compat AS VARCHAR(5)) + ')' ELSE '' END
        + CASE WHEN d.collation_name <> CAST(SERVERPROPERTY('Collation') AS SYSNAME) THEN ', collation differs from server' ELSE '' END AS info
) f
ORDER BY
    CASE WHEN f.crit <> '' THEN 1 WHEN f.warn <> '' THEN 2 WHEN f.info <> '' THEN 3 ELSE 4 END,
    d.name;

DROP TABLE #data_used;
