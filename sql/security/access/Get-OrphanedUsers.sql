/*
Script Name : Get-OrphanedUsers
Category    : security-and-permissions
Purpose     : Database users whose SID matches no server login, and whether a login of the
              same name exists (remap it) or not (create the login, or drop the user).
Author      : Peter Whyte (https://sqldba.blog/dba-scripts-get-orphaned-users/)
Requires    : VIEW ANY DEFINITION, plus access to each online database it inspects.
              Without VIEW ANY DEFINITION it returns no rows, not an error.
HealthCheck : Yes
Notes       : Users created WITHOUT LOGIN and contained database users are excluded by design.
              status CHECK: a Windows user or group that may still connect through a group login.
              SQL Server 2012+.
*/
-- SAFE:ReadOnly
-- IMPACT:Low
SET NOCOUNT ON;
SET QUOTED_IDENTIFIER ON;

IF OBJECT_ID('tempdb..#orphaned') IS NOT NULL DROP TABLE #orphaned;

CREATE TABLE #orphaned (
    database_name NVARCHAR(128),
    user_name NVARCHAR(128),
    user_type NVARCHAR(60),
    matching_login NVARCHAR(128) NULL,
    create_date DATETIME
);

DECLARE @sql NVARCHAR(MAX) = N'';
/* Login names resolve in the server collation. A database on a different collation (a case-sensitive
   vendor database, say) makes a bare sp2.name = dp.name fail with Msg 468 and abort the whole run. */
DECLARE @server_collation SYSNAME = CONVERT(SYSNAME, SERVERPROPERTY('Collation'));
/* A Windows user or group with no login of its own can still connect through a Windows group login,
   so it is only certain to be orphaned when the server has no group logins at all: otherwise CHECK. */
DECLARE @has_group_login BIT = CASE WHEN EXISTS (SELECT 1 FROM sys.server_principals WHERE type = 'G') THEN 1 ELSE 0 END;

SELECT @sql += N'
USE ' + QUOTENAME(name) + N';
INSERT INTO #orphaned
SELECT
    DB_NAME() AS database_name,
    dp.name AS user_name,
    dp.type_desc AS user_type,
    (SELECT TOP (1) sp2.name
     FROM sys.server_principals AS sp2
     WHERE sp2.name = dp.name COLLATE ' + @server_collation + N'
       AND sp2.type IN (''S'', ''U'', ''G'')) AS matching_login,
    dp.create_date
FROM sys.database_principals AS dp
WHERE dp.type IN (''S'', ''U'', ''G'')
  AND dp.principal_id > 4
  AND dp.sid IS NOT NULL
  AND dp.authentication_type IN (1, 3)   /* 1 INSTANCE, 3 WINDOWS. Excludes 0 NONE (WITHOUT LOGIN) and 2 DATABASE (contained). */
  AND dp.name NOT IN (''guest'', ''INFORMATION_SCHEMA'', ''sys'', ''dbo'')
  AND NOT EXISTS (
      SELECT 1
      FROM sys.server_principals AS sp
      WHERE sp.sid = dp.sid
  );
'
FROM sys.databases
WHERE state_desc = 'ONLINE'
  AND database_id <> 2            /* tempdb is rebuilt at every startup */
  AND HAS_DBACCESS(name) = 1;     /* skip what this account cannot open, rather than failing the whole run */

EXEC sys.sp_executesql @sql;

SELECT
    database_name,
    user_name,
    user_type,
    matching_login,
    create_date,
    CASE WHEN user_type = 'SQL_USER' OR @has_group_login = 0 THEN 'ORPHANED'
         ELSE 'CHECK - may connect through a Windows group login' END AS status
FROM #orphaned
ORDER BY CASE WHEN user_type = 'SQL_USER' OR @has_group_login = 0 THEN 0 ELSE 1 END,
         CASE WHEN matching_login IS NULL THEN 1 ELSE 0 END, database_name, user_name;

DROP TABLE #orphaned;
