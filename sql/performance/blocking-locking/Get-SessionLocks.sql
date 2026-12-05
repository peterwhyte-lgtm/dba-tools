/*
Script Name : Get-SessionLocks
Category    : performance
Purpose     : Locks held and requested per session, grouped by table, with plain-English lock modes.
Author      : Peter Whyte (https://sqldba.blog)
Requires    : VIEW SERVER STATE
Notes       : Set @SessionId to look at one session, or leave it NULL for all user sessions. Waiting locks (WAIT, CONVERT) sort first.
              Table names are resolved by reading the catalog of each database that has locks, waiting 3 seconds at most; a database busy with DDL is skipped.
*/
-- SAFE:ReadOnly
-- IMPACT:Low
SET NOCOUNT ON;
SET QUOTED_IDENTIFIER ON;

DECLARE @SessionId INT = NULL;
SET LOCK_TIMEOUT 3000;
DECLARE @database_id INT;
DECLARE @sql NVARCHAR(MAX);

CREATE TABLE #names (database_id INT, object_id INT, hobt_id BIGINT, is_base BIT, table_name NVARCHAR(300));

DECLARE db_cursor CURSOR LOCAL FAST_FORWARD FOR
    SELECT DISTINCT l.resource_database_id
    FROM sys.dm_tran_locks AS l
    JOIN sys.databases AS d ON d.database_id = l.resource_database_id AND d.state = 0
    WHERE l.resource_type IN ('OBJECT', 'KEY', 'PAGE', 'RID', 'HOBT')
      AND (@SessionId IS NULL OR l.request_session_id = @SessionId);
OPEN db_cursor;
FETCH NEXT FROM db_cursor INTO @database_id;
WHILE @@FETCH_STATUS = 0
BEGIN
    SET @sql = N'USE ' + QUOTENAME(DB_NAME(@database_id)) + N';
        INSERT #names (database_id, object_id, hobt_id, is_base, table_name)
        SELECT DB_ID(), o.object_id, p.hobt_id,
            CASE WHEN p.index_id IN (0, 1) AND p.partition_number = 1 THEN 1 ELSE 0 END, QUOTENAME(SCHEMA_NAME(o.schema_id)) + N''.'' + QUOTENAME(o.name)
        FROM sys.partitions AS p
        JOIN sys.objects AS o ON o.object_id = p.object_id;';
    BEGIN TRY
        EXEC sys.sp_executesql @sql;
    END TRY
    BEGIN CATCH
        /* Catalog views were locked by DDL in that database: skip it, its tables show as not resolved. */
    END CATCH;
    FETCH NEXT FROM db_cursor INTO @database_id;
END;
CLOSE db_cursor;
DEALLOCATE db_cursor;
SET LOCK_TIMEOUT -1;

WITH locks AS (
    SELECT
        l.request_session_id AS session_id,
        s.login_name,
        DB_NAME(l.resource_database_id) AS database_name,
        COALESCE(h.table_name, l.resource_type + ' lock (table name not resolved)') AS locked_object,
        CASE l.resource_type
            WHEN 'OBJECT' THEN 'Whole table'
            WHEN 'KEY' THEN 'Row (index key)'
            WHEN 'RID' THEN 'Row (heap)'
            WHEN 'PAGE' THEN 'Page'
            WHEN 'HOBT' THEN 'Heap or B-tree'
            WHEN 'METADATA' THEN 'Metadata'
            ELSE l.resource_type
        END AS lock_level,
        CASE l.request_mode
            WHEN 'S' THEN 'Shared (read)'
            WHEN 'U' THEN 'Update (about to write)'
            WHEN 'X' THEN 'Exclusive (write)'
            WHEN 'IS' THEN 'Intent shared'
            WHEN 'IU' THEN 'Intent update'
            WHEN 'IX' THEN 'Intent exclusive'
            WHEN 'SIX' THEN 'Shared with intent exclusive'
            WHEN 'Sch-S' THEN 'Schema stability'
            WHEN 'Sch-M' THEN 'Schema modification'
            ELSE l.request_mode
        END AS lock_mode,
        CASE l.request_status
            WHEN 'GRANT' THEN 'Held'
            WHEN 'WAIT' THEN 'WAITING'
            WHEN 'CONVERT' THEN 'WAITING (converting)'
            ELSE l.request_status
        END AS lock_state
    FROM sys.dm_tran_locks AS l
    JOIN sys.dm_exec_sessions AS s ON s.session_id = l.request_session_id
    LEFT JOIN #names AS h
        ON h.database_id = l.resource_database_id
       AND (   (l.resource_type = 'OBJECT' AND h.is_base = 1 AND h.object_id = l.resource_associated_entity_id)
            OR (l.resource_type IN ('KEY', 'PAGE', 'RID', 'HOBT') AND h.hobt_id = l.resource_associated_entity_id))
    WHERE l.resource_type <> 'DATABASE'
      AND l.request_session_id <> @@SPID
      AND (@SessionId IS NULL AND s.is_user_process = 1 OR l.request_session_id = @SessionId)
)
SELECT
    session_id, login_name, database_name, locked_object, lock_level, lock_mode, lock_state,
    COUNT(*) AS lock_count
FROM locks
GROUP BY session_id, login_name, database_name, locked_object, lock_level, lock_mode, lock_state
ORDER BY CASE WHEN lock_state = 'Held' THEN 1 ELSE 0 END, session_id, database_name, locked_object;

DROP TABLE #names;
