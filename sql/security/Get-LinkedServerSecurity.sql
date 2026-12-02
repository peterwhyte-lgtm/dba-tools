/*
Script Name : Get-LinkedServerSecurity
Category    : security
Purpose     : Lists linked servers with their security context: how local logins map to
              remote logins. A catch-all mapping with stored credentials is the highest risk.
Author      : Peter Whyte (https://sqldba.blog/dba-scripts-get-linked-servers/)
Requires    : VIEW ANY DEFINITION or sysadmin
HealthCheck : Yes
*/
-- SAFE:ReadOnly
-- IMPACT:Low
SET NOCOUNT ON;
SET QUOTED_IDENTIFIER ON;

/*
  local_principal_id = 0 is the catch-all mapping (any login without its own mapping).
  Risk: HIGH = stored remote credentials; MEDIUM = impersonation; LOW = mapping with no
  credentials (connects with none); NONE = no mapping row, every connection refused (Msg 7416);
  UNKNOWN = anything else.
*/

SELECT
    s.name AS linked_server,
    s.product,
    s.provider,
    s.data_source,
    ISNULL(s.catalog, '') AS remote_catalog,
    CASE
        WHEN ll.server_id IS NULL THEN '(no login mappings)'
        ELSE ISNULL(SUSER_SNAME(NULLIF(ll.local_principal_id, 0)), '(any login)')
    END AS local_login,
    CASE
        WHEN ll.uses_self_credential = 1
            THEN 'Impersonate - context of the calling login'
        WHEN ll.remote_name IS NOT NULL AND ll.local_principal_id = 0
            THEN 'Catch-all mapping -> ' + ll.remote_name
        WHEN ll.remote_name IS NOT NULL
            THEN 'Explicit mapping -> ' + ll.remote_name
        WHEN ll.server_id IS NULL
            THEN 'Not be made - no login mappings, connections are refused'
        ELSE 'No security context - connects with no credentials'
    END AS security_context,
    ll.uses_self_credential,
    ll.remote_name AS remote_login,
    CASE
        WHEN ll.remote_name IS NOT NULL AND ll.local_principal_id = 0
            THEN 'HIGH - catch-all with stored credentials'
        WHEN ll.remote_name IS NOT NULL AND ll.local_principal_id != 0
            THEN 'HIGH - explicit mapping with stored credentials'
        WHEN ll.uses_self_credential = 1
            THEN 'MEDIUM - impersonation (caller context)'
        WHEN ll.remote_name IS NULL AND ll.uses_self_credential = 0
            THEN 'LOW - no security context (connects with no credentials)'
        WHEN ll.server_id IS NULL
            THEN 'NONE - no login mappings (all connections refused)'
        ELSE 'UNKNOWN'
    END AS risk_level,
    s.is_remote_login_enabled,
    s.is_rpc_out_enabled,
    s.modify_date AS last_modified
FROM sys.servers s
LEFT JOIN sys.linked_logins ll ON ll.server_id = s.server_id
WHERE s.is_linked = 1
ORDER BY
    CASE
        WHEN ll.remote_name IS NOT NULL AND ll.local_principal_id = 0 THEN 1
        WHEN ll.remote_name IS NOT NULL THEN 2
        WHEN ll.uses_self_credential = 1 THEN 3
        ELSE 4
    END,
    s.name,
    ll.local_principal_id;
