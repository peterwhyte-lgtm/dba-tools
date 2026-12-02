/*
Script Name : Get-DiskSpace
Category    : storage-capacity-management
Purpose     : Show free and used space per volume that hosts SQL Server database files.
Author      : Peter Whyte (https://sqldba.blog/dba-scripts-get-disk-space/)
Requires    : VIEW SERVER STATE
Notes       : Only volumes holding a database file appear; for every drive use Get-DiskSpaceSummary.ps1.
HealthCheck : Yes
*/
-- SAFE:ReadOnly
-- IMPACT:Low
SET NOCOUNT ON;

-- Group on the volume identity only: byte counts can change mid-query and would duplicate rows.
SELECT
    vs.volume_mount_point,
    vs.logical_volume_name,
    CAST(MAX(vs.total_bytes)     / 1024.0 / 1024 / 1024 AS DECIMAL(10,2)) AS total_gb,
    CAST(MIN(vs.available_bytes) / 1024.0 / 1024 / 1024 AS DECIMAL(10,2)) AS free_gb,
    CAST((MAX(vs.total_bytes) - MIN(vs.available_bytes)) / 1024.0 / 1024 / 1024
         AS DECIMAL(10,2))                                                AS used_gb,
    CAST(100.0 * MIN(vs.available_bytes) / NULLIF(MAX(vs.total_bytes), 0)
         AS DECIMAL(5,1))                                                 AS free_pct
FROM sys.master_files AS mf
CROSS APPLY sys.dm_os_volume_stats(mf.database_id, mf.file_id) AS vs
GROUP BY vs.volume_mount_point, vs.logical_volume_name
ORDER BY free_pct ASC;
