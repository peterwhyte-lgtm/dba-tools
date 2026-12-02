/*
Script Name : Get-DatabaseSnapshotInventory
Category    : monitoring
Purpose     : Every database snapshot with its source, age and the real size of its sparse file on disk.
Author      : Peter Whyte (https://sqldba.blog/dba-scripts-get-database-snapshot-inventory/)
Requires    : VIEW ANY DEFINITION, VIEW SERVER PERFORMANCE STATE (VIEW SERVER STATE before SQL Server 2022)
*/
-- SAFE:ReadOnly
-- IMPACT:Low
--
-- allocated_mb is the fixed maximum (source size at creation); size_on_disk_mb is the real footprint.
-- Without VIEW ANY DEFINITION the script returns 0 rows and no error.
SET NOCOUNT ON;
SET QUOTED_IDENTIFIER ON;

SELECT
    s.name AS snapshot_name,
    src.name AS source_database,
    s.create_date,
    DATEDIFF(DAY, s.create_date, GETDATE()) AS age_days,
    s.state_desc,
    src.recovery_model_desc,
    CAST(SUM(CAST(f.size AS BIGINT) * 8.0 / 1024) AS DECIMAL(20,2)) AS allocated_mb,
    CAST(SUM(vfs.size_on_disk_bytes) / 1048576.0 AS DECIMAL(20,2)) AS size_on_disk_mb
FROM sys.databases s
JOIN sys.databases src ON src.database_id = s.source_database_id
JOIN sys.master_files f ON f.database_id = s.database_id
CROSS APPLY sys.dm_io_virtual_file_stats(s.database_id, f.file_id) vfs
GROUP BY s.name, src.name, s.create_date, s.state_desc, src.recovery_model_desc
ORDER BY s.create_date ASC;
