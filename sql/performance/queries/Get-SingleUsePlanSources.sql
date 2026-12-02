/*
Script Name : Get-SingleUsePlanSources
Category    : performance
Purpose     : Groups the single-use ad hoc plans in the plan cache by query shape (query_hash),
              so the one application query filling CACHESTORE_SQLCP with near-identical plans
              is named, with its plan count, the memory it holds and a sample of its text.
Author      : Peter Whyte (https://sqldba.blog)
Requires    : VIEW SERVER STATE (VIEW SERVER PERFORMANCE STATE is enough on SQL Server 2022 and later)
Notes       : Counts full compiled plans only. Once OPTIMIZE FOR AD HOC WORKLOADS is on, a
              first execution caches a small stub instead of a plan, and stubs are left out.
              A plan with no row in sys.dm_exec_query_stats is grouped under a NULL query_hash.
              Reads every single-use ad hoc plan in the cache, so on a cache of hundreds of
              thousands of plans it takes a few seconds. Run Get-PlanCacheHealth first for size.
HealthCheck : No
*/
-- SAFE:ReadOnly
-- IMPACT:Low
SET NOCOUNT ON;
SET QUOTED_IDENTIFIER ON;

DECLARE @Top int = 20;   -- query shapes to return, largest first

/*
  DESIGN: One result set, one row per query shape. Literal values make every execution a new
  plan, but the plans share a query_hash. Grouping on it turns 10,000 rows into one, with a
  sample of the text and the database it ran in.
  sqlcp_clerk_mb is the whole CACHESTORE_SQLCP memory clerk (ad hoc and prepared plans), the
  same on every row; pct_of_sqlcp is this shape's share of it.
*/
WITH single_use AS (
    SELECT
        cp.plan_handle,
        CAST(cp.size_in_bytes AS bigint) AS size_in_bytes,
        qs.query_hash,
        qs.creation_time
    FROM sys.dm_exec_cached_plans AS cp
    OUTER APPLY (SELECT TOP (1) s.query_hash, s.creation_time
                 FROM sys.dm_exec_query_stats AS s
                 WHERE s.plan_handle = cp.plan_handle
                 ORDER BY s.statement_start_offset) AS qs
    WHERE cp.objtype = N'Adhoc'
      AND cp.cacheobjtype = N'Compiled Plan'
      AND cp.usecounts = 1
),
grouped AS (
    SELECT
        query_hash,
        COUNT(*) AS single_use_plans,
        SUM(size_in_bytes) AS total_bytes,
        MIN(creation_time) AS first_cached,
        MAX(creation_time) AS last_cached,
        MAX(plan_handle) AS sample_plan_handle
    FROM single_use
    GROUP BY query_hash
)
SELECT TOP (@Top)
    g.query_hash,
    g.single_use_plans,
    CAST(g.total_bytes / 1048576.0 AS decimal(10,1)) AS single_use_mb,
    CAST(c.sqlcp_kb / 1024.0 AS decimal(10,1)) AS sqlcp_clerk_mb,
    CAST(100.0 * g.total_bytes / NULLIF(c.sqlcp_kb * 1024.0, 0) AS decimal(5,1)) AS pct_of_sqlcp,
    DB_NAME(pa.dbid) AS database_name,
    g.first_cached,
    g.last_cached,
    LEFT(LTRIM(st.text), 200) AS sample_text
FROM grouped AS g
CROSS JOIN (SELECT SUM(CAST(mc.pages_kb AS bigint)) AS sqlcp_kb
            FROM sys.dm_os_memory_clerks AS mc
            WHERE mc.type = N'CACHESTORE_SQLCP') AS c
OUTER APPLY sys.dm_exec_sql_text(g.sample_plan_handle) AS st
OUTER APPLY (SELECT CONVERT(int, a.value) AS dbid
             FROM sys.dm_exec_plan_attributes(g.sample_plan_handle) AS a
             WHERE a.attribute = N'dbid') AS pa
ORDER BY g.total_bytes DESC;
