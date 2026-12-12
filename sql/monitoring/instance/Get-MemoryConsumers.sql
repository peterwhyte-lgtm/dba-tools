/*
Script Name : Get-MemoryConsumers
Category    : configuration-and-environment
Purpose     : Show what is using SQL Server's memory: the top memory clerks by MB, then the
              buffer pool broken down by database.
Author      : Peter Whyte (https://sqldba.blog)
Requires    : VIEW SERVER STATE (VIEW SERVER PERFORMANCE STATE is enough on SQL Server 2022 and later)
Notes       : The buffer pool breakdown reads sys.dm_os_buffer_descriptors, one row per cached
              8 KB page. On a server with hundreds of GB of memory that scan can take a minute
              or more and uses CPU while it runs, so do not schedule it or run it in a loop.
              pct_of_type is the share within the row's own consumer_type: of all memory clerk
              memory for a clerk, of all cached data pages for a database.
              Change @Top to see more rows of each type.
HealthCheck : No
*/
-- SAFE:ReadOnly
-- IMPACT:Medium
SET NOCOUNT ON;
SET QUOTED_IDENTIFIER ON;

DECLARE @Top INT = 10;

WITH clerks AS (
    SELECT
        mc.type AS consumer,
        SUM(mc.pages_kb) / 1024.0 AS memory_mb
    FROM sys.dm_os_memory_clerks AS mc
    GROUP BY mc.type
),
buffer_pool AS (
    SELECT
        bd.database_id,
        COUNT_BIG(*) * 8 / 1024.0 AS memory_mb
    FROM sys.dm_os_buffer_descriptors AS bd
    GROUP BY bd.database_id
),
consumers AS (
    SELECT
        1 AS type_order,
        'Memory clerk' AS consumer_type,
        CAST(c.consumer AS NVARCHAR(128)) AS consumer,
        c.memory_mb,
        SUM(c.memory_mb) OVER () AS type_total_mb,
        ROW_NUMBER() OVER (ORDER BY c.memory_mb DESC) AS rank_in_type
    FROM clerks AS c
    WHERE c.memory_mb > 0
    UNION ALL
    SELECT
        2 AS type_order,
        'Buffer pool database' AS consumer_type,
        CAST(CASE
            WHEN bp.database_id = 32767 THEN 'Resource database'
            ELSE COALESCE(DB_NAME(bp.database_id), 'database_id ' + CAST(bp.database_id AS VARCHAR(10)))
        END AS NVARCHAR(128)) AS consumer,
        bp.memory_mb,
        SUM(bp.memory_mb) OVER () AS type_total_mb,
        ROW_NUMBER() OVER (ORDER BY bp.memory_mb DESC) AS rank_in_type
    FROM buffer_pool AS bp
)
SELECT
    c.consumer_type,
    c.consumer,
    CAST(c.memory_mb AS DECIMAL(18,2)) AS memory_mb,
    CAST(100.0 * c.memory_mb / NULLIF(c.type_total_mb, 0) AS DECIMAL(5,1)) AS pct_of_type,
    CASE
        WHEN c.consumer_type = 'Buffer pool database' THEN 'Data and index pages of this database held in the buffer pool'
        WHEN c.consumer = 'MEMORYCLERK_SQLBUFFERPOOL' THEN 'Buffer pool: cached data and index pages (by database in the rows below)'
        WHEN c.consumer = 'CACHESTORE_SQLCP' THEN 'Plan cache: ad hoc and prepared statement plans'
        WHEN c.consumer = 'CACHESTORE_OBJCP' THEN 'Plan cache: stored procedure, function and trigger plans'
        WHEN c.consumer = 'CACHESTORE_PHDR' THEN 'Plan cache: parsed views, constraints and defaults'
        WHEN c.consumer = 'MEMORYCLERK_SQLQUERYEXEC' THEN 'Query execution: sorts, hashes and other memory grants in use'
        WHEN c.consumer = 'MEMORYCLERK_SQLQERESERVATIONS' THEN 'Memory grants reserved for running queries'
        WHEN c.consumer = 'MEMORYCLERK_SQLOPTIMIZER' THEN 'Query optimizer: memory used while compiling plans'
        WHEN c.consumer = 'MEMORYCLERK_SQLQUERYPLAN' THEN 'Query plan storage outside the plan cache stores'
        WHEN c.consumer = 'OBJECTSTORE_LOCK_MANAGER' THEN 'Lock manager: memory for held and waiting locks'
        WHEN c.consumer = 'MEMORYCLERK_SQLSTORENG' THEN 'Storage engine structures'
        WHEN c.consumer = 'MEMORYCLERK_SQLGENERAL' THEN 'General engine allocations'
        WHEN c.consumer = 'MEMORYCLERK_SQLCLR' THEN 'CLR: .NET code hosted in SQL Server'
        WHEN c.consumer = 'MEMORYCLERK_SQLCONNECTIONPOOL' THEN 'Connection memory, including cached prepared handles'
        WHEN c.consumer = 'MEMORYCLERK_SOSNODE' THEN 'SQLOS scheduler and node structures'
        WHEN c.consumer = 'MEMORYCLERK_SQLLOGPOOL' THEN 'Log pool: cached transaction log blocks'
        WHEN c.consumer = 'MEMORYCLERK_XTP' THEN 'In-Memory OLTP: memory-optimized tables and indexes'
        WHEN c.consumer = 'MEMORYCLERK_XE' THEN 'Extended Events sessions'
        WHEN c.consumer = 'MEMORYCLERK_XE_BUFFER' THEN 'Extended Events session buffers'
        WHEN c.consumer = 'MEMORYCLERK_QUERYDISKSTORE' THEN 'Query Store'
        WHEN c.consumer = 'MEMORYCLERK_QUERYDISKSTORE_HASHMAP' THEN 'Query Store: in-memory lookup of tracked queries'
        WHEN c.consumer = 'CACHESTORE_COLUMNSTOREOBJECTPOOL' THEN 'Columnstore object pool: cached columnstore segments'
        WHEN c.consumer = 'CACHESTORE_SYSTEMROWSET' THEN 'Cached internal system rowsets'
        WHEN c.consumer = 'CACHESTORE_XPROC' THEN 'Extended stored procedure cache'
        WHEN c.consumer = 'CACHESTORE_SEHOBTCOLUMNATTRIBUTE' THEN 'Storage engine metadata cache for heaps and B-trees'
        WHEN c.consumer = 'USERSTORE_TOKENPERM' THEN 'Security token and permission cache'
        WHEN c.consumer = 'USERSTORE_SCHEMAMGR' THEN 'Schema manager: cached object metadata'
        WHEN c.consumer = 'USERSTORE_DBMETADATA' THEN 'Database metadata cache'
        WHEN c.consumer = 'USERSTORE_OBJPERM' THEN 'Object permission cache'
        WHEN c.consumer = 'OBJECTSTORE_SNI_PACKET' THEN 'Network packet buffers'
        WHEN c.consumer = 'OBJECTSTORE_SERVICE_BROKER' THEN 'Service Broker'
        WHEN c.consumer = 'MEMORYCLERK_SQLTRACE' THEN 'SQL Trace buffers'
        WHEN c.consumer = 'MEMORYCLERK_FULLTEXT' THEN 'Full-text search'
        WHEN c.consumer = 'MEMORYCLERK_SQLHTTP' THEN 'HTTP and external endpoint calls'
        WHEN c.consumer = 'MEMORYCLERK_SQLUTILITIES' THEN 'Utilities such as backup, restore and log shipping'
        WHEN c.consumer = 'MEMORYCLERK_BACKUP' THEN 'Backup and restore buffers'
        ELSE 'See sys.dm_os_memory_clerks in the SQL Server documentation'
    END AS what_it_is
FROM consumers AS c
WHERE c.rank_in_type <= @Top
ORDER BY c.type_order, c.memory_mb DESC, c.consumer;
