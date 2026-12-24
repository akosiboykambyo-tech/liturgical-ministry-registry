-- REVIEW ONLY. Execute ONLY in approved disposable fixture at present.
-- Any deployed metadata collection requires separate explicit authorization.
-- No business rows, auth identities, credentials, policy expressions, function
-- bodies, Storage object names or URLs are selected. Read-only snapshot.
BEGIN READ ONLY;
SET LOCAL statement_timeout='30s';
SELECT current_setting('server_version') AS engine_version;
-- Relation coverage, including dependent tables if present.
WITH targets AS (
 SELECT c.oid,n.nspname,c.relname,c.relrowsecurity,c.relforcerowsecurity,c.relowner
 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
 WHERE c.relkind IN ('r','p','v','m') AND (
 n.nspname='registry_private' OR
 (n.nspname='public' AND c.relname IN ('members','member_ministries','duplicate_flags','import_batches','audit_logs',
 'certificate_downloads','recommendation_renewal_memberships','name_correction_requests','public_reports'))))
SELECT t.nspname,t.relname,t.relrowsecurity,t.relforcerowsecurity,
 r.rolname,has_schema_privilege(r.oid,t.nspname,'USAGE') AS schema_usage,
 has_table_privilege(r.oid,t.oid,'SELECT') AS can_select,
 has_table_privilege(r.oid,t.oid,'INSERT') OR has_any_column_privilege(r.oid,t.oid,'INSERT') AS can_insert,
 has_table_privilege(r.oid,t.oid,'UPDATE') OR has_any_column_privilege(r.oid,t.oid,'UPDATE') AS can_update,
 has_table_privilege(r.oid,t.oid,'DELETE') AS can_delete,
 has_table_privilege(r.oid,t.oid,'TRUNCATE') AS can_truncate,
 r.rolbypassrls,r.rolsuper
FROM targets t CROSS JOIN pg_roles r WHERE r.rolname IN ('anon','authenticated','service_role')
ORDER BY 1,2,5;
-- SECURITY DEFINER entrypoints, exact signatures and effective execute rights.
SELECT n.nspname,p.proname,pg_get_function_identity_arguments(p.oid) AS signature,
 p.prosecdef,COALESCE((SELECT bool_or(x='search_path=""') FROM unnest(p.proconfig) x),false) AS empty_search_path,
 r.rolname,has_function_privilege(r.oid,p.oid,'EXECUTE') AS can_execute,
 has_schema_privilege(r.oid,n.oid,'USAGE') AS schema_usage
FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace CROSS JOIN pg_roles r
WHERE n.nspname IN ('public','registry_private') AND
 (p.prosecdef OR p.proname LIKE 'v2\_%' ESCAPE '\' OR p.proname LIKE 'registry\_%' ESCAPE '\')
 AND r.rolname IN ('anon','authenticated','service_role')
ORDER BY 1,2,3,6;
-- Catalog-only policy and trigger inventory. No expressions or identity values.
SELECT schemaname,tablename,cmd,permissive,count(*) AS policy_count
FROM pg_policies WHERE schemaname IN ('public','registry_private','storage')
GROUP BY 1,2,3,4 ORDER BY 1,2,3,4;
SELECT n.nspname,c.relname,t.tgname,t.tgenabled,p.proname
FROM pg_trigger t JOIN pg_class c ON c.oid=t.tgrelid JOIN pg_namespace n ON n.oid=c.relnamespace
JOIN pg_proc p ON p.oid=t.tgfoid WHERE NOT t.tgisinternal AND n.nspname IN ('public','registry_private')
ORDER BY 1,2,3;
SELECT n.nspname,c.relname,k.conname,k.contype,k.convalidated,
 CASE WHEN k.contype='f' THEN k.confrelid::regclass::text END AS referenced_relation,
 CASE WHEN k.contype='f' THEN k.confdeltype::text END AS delete_action
FROM pg_constraint k JOIN pg_class c ON c.oid=k.conrelid JOIN pg_namespace n ON n.oid=c.relnamespace
WHERE n.nspname IN ('public','registry_private') AND k.contype IN ('f','u','p','c')
ORDER BY 1,2,3;
-- Role-level inheritance and default ACLs for API roles; does not enumerate users.
SELECT g.rolname AS granted_role,m.rolname AS member_role,a.admin_option
FROM pg_auth_members a JOIN pg_roles g ON g.oid=a.roleid JOIN pg_roles m ON m.oid=a.member
WHERE m.rolname IN ('anon','authenticated','service_role') OR g.rolname IN ('anon','authenticated','service_role')
ORDER BY 1,2;
SELECT coalesce(n.nspname,'<global>') AS scope,d.defaclobjtype,
 CASE WHEN x.grantee=0 THEN 'PUBLIC' ELSE r.rolname END AS grantee,x.privilege_type,x.is_grantable
FROM pg_default_acl d LEFT JOIN pg_namespace n ON n.oid=d.defaclnamespace
CROSS JOIN LATERAL aclexplode(d.defaclacl) x LEFT JOIN pg_roles r ON r.oid=x.grantee
WHERE (n.nspname IN ('public','registry_private') OR d.defaclnamespace=0)
AND (x.grantee=0 OR r.rolname IN ('anon','authenticated','service_role'))
ORDER BY 1,2,3,4;
ROLLBACK;
