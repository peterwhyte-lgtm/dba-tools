/*
Script Name : Get-PlanCacheHealth
Category    : performance
Purpose     : Plan cache composition by object type: single-use plan bloat, ad-hoc SQL pressure
              and total memory. A high single-use share on Adhoc plans means unparameterised queries.
Author      : Peter Whyte (https://sqldba.blog/dba-scripts-get-query-performance-deep-dive/)
Requires    : VIEW SERVER STATE (VIEW SERVER PERFORMANCE STATE is enough on SQL Server 2022 and later)
Notes       : WARN needs both a single-use ratio over 60% and at least 100 MB of single-use Adhoc
              plans. A ratio on its own fires on a handful of plans, and once OPTIMIZE FOR AD HOC
              WORKLOADS is on, the single-use entries are small stubs, so the size gate keeps it quiet.
Thanks      : Jeffrey Belina, BIGINT fix for the size_in_bytes overflow (GitHub PR #3)
HealthCheck : Yes
*/
-- SAFE:ReadOnly
-- IMPACT:Low
SET NOCOUNT ON;
SET QUOTED_IDENTIFIER ON;

/*
  DESIGN: One result set, one row per plan type (objtype): plan counts, the single-use
  ratio, and the memory held by all plans and by single-use plans.
  Single-use plans (usecounts = 1) waste cache memory and indicate ad-hoc workloads.
  Remedies: OPTIMIZE FOR AD HOC WORKLOADS, sp_executesql, or forced parameterisation.
*/

-- By plan type
SELECT
    cp.objtype AS plan_type,
    COUNT(*) AS plan_count,
    SUM(cp.usecounts) AS total_use_count,
    SUM(CASE WHEN cp.usecounts = 1 THEN 1 ELSE 0 END) AS single_use_plan_count,
    CAST(
        100.0 * SUM(CASE WHEN cp.usecounts = 1 THEN 1 ELSE 0 END)
        / NULLIF(COUNT(*), 0)
    AS decimal(5,1)) AS single_use_pct,
    CAST(SUM(TRY_CAST(cp.size_in_bytes AS BIGINT)) / 1048576.0 AS decimal(10,1)) AS total_mb,
    CAST(SUM(CASE WHEN cp.usecounts = 1 THEN TRY_CAST(cp.size_in_bytes AS BIGINT) ELSE 0 END) / 1048576.0 AS decimal(10,1)) AS single_use_mb,
    CASE
        WHEN CAST(
                100.0 * SUM(CASE WHEN cp.usecounts = 1 THEN 1 ELSE 0 END)
                / NULLIF(COUNT(*), 0)
             AS decimal(5,1)) > 60
            AND cp.objtype = 'Adhoc'
            AND SUM(CASE WHEN cp.usecounts = 1 THEN TRY_CAST(cp.size_in_bytes AS BIGINT) ELSE 0 END) >= 104857600 /* 100 MB */
            THEN 'WARN - high ad-hoc single-use ratio; consider OPTIMIZE FOR AD HOC WORKLOADS'
        ELSE 'OK'
    END AS recommendation
FROM sys.dm_exec_cached_plans cp
GROUP BY cp.objtype
ORDER BY total_mb DESC;

