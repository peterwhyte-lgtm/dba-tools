/*
Script Name : Get-DatabaseGrowthRisk
Category    : storage-capacity-management
Purpose     : Flag databases approaching their configured file size limits, judged by the tightest capped file:
              MB left before it hits its cap and the percent of that cap already used.
Author      : Peter Whyte (https://sqldba.blog/dba-scripts-get-database-growth-risk-and-forecast/)
Requires    : VIEW ANY DATABASE
HealthCheck : Yes
Notes       : max_size -1 and 268435456 (the 2 TB log default) both mean no configured ceiling.
              The status follows the capped file with the least room: one full file stops writes even when
              the database total looks fine. Databases with no capped file read UNLIMITED.
*/
-- SAFE:ReadOnly
-- IMPACT:Low
SET NOCOUNT ON;
SET QUOTED_IDENTIFIER ON;

WITH files AS (
    SELECT
        d.name AS database_name,
        mf.name AS file_name,
        mf.type_desc,
        mf.size * 8.0 / 1024 AS size_mb,
        CASE WHEN mf.max_size IN (-1, 268435456) THEN NULL ELSE mf.max_size * 8.0 / 1024 END AS cap_mb
    FROM sys.databases AS d
    JOIN sys.master_files AS mf ON d.database_id = mf.database_id
    WHERE d.database_id > 4
),
tightest AS (
    SELECT database_name, file_name, size_mb, cap_mb,
        ROW_NUMBER() OVER (PARTITION BY database_name ORDER BY size_mb / cap_mb DESC, cap_mb - size_mb) AS rn
    FROM files
    WHERE cap_mb IS NOT NULL
),
db_sizes AS (
    SELECT
        database_name,
        CAST(SUM(CASE WHEN type_desc = 'ROWS' THEN size_mb END) AS DECIMAL(18,2)) AS data_mb,
        CAST(SUM(CASE WHEN type_desc = 'LOG' THEN size_mb END) AS DECIMAL(18,2)) AS log_mb,
        CAST(SUM(ISNULL(cap_mb, 0)) AS DECIMAL(18,2)) AS growth_limit_mb,
        SUM(CASE WHEN cap_mb IS NULL THEN 1 ELSE 0 END) AS unlimited_files
    FROM files
    GROUP BY database_name
)
SELECT
    s.database_name,
    s.data_mb,
    s.log_mb,
    CAST(ISNULL(s.data_mb, 0) + ISNULL(s.log_mb, 0) AS DECIMAL(18,2)) AS total_mb,
    s.growth_limit_mb,
    s.unlimited_files,
    t.file_name AS tightest_file,
    CAST(t.cap_mb - t.size_mb AS DECIMAL(18,2)) AS mb_left_before_cap,
    CAST(100.0 * t.size_mb / NULLIF(t.cap_mb, 0) AS DECIMAL(5,1)) AS pct_of_cap_used,
    CASE
        WHEN t.file_name IS NULL THEN 'UNLIMITED'
        WHEN t.size_mb >= t.cap_mb THEN 'AT_LIMIT'
        WHEN t.size_mb >= t.cap_mb * 0.85 THEN 'NEAR_LIMIT'
        ELSE 'OK'
    END AS growth_status
FROM db_sizes AS s
LEFT JOIN tightest AS t ON t.database_name = s.database_name AND t.rn = 1
ORDER BY
    CASE WHEN t.file_name IS NULL THEN 1 ELSE 0 END,
    100.0 * t.size_mb / NULLIF(t.cap_mb, 0) DESC,
    total_mb DESC;
