-- Metadata only: no business rows, identities, credentials or private object data.
-- Run in read-only transaction against independently verified source project.
BEGIN READ ONLY;
WITH rels AS (
 SELECT n.nspname AS ns,c.relname AS name,c.oid,c.relkind,c.relrowsecurity,c.relforcerowsecurity,c.relowner,c.relacl
 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
 WHERE (n.nspname IN ('public','registry_private') AND c.relkind IN ('r','p','v','m','S')) OR (n.nspname='storage' AND c.relname IN ('objects','buckets'))
), catalog AS (
 SELECT 'relations' AS section, ns||'.'||name AS name,
 jsonb_build_array(relkind,relrowsecurity,relforcerowsecurity,pg_get_userbyid(relowner),relacl::text) AS value FROM rels
 UNION ALL
 SELECT 'columns',r.ns||'.'||r.name||'.'||a.attname,jsonb_build_array(a.attnum,format_type(a.atttypid,a.atttypmod),a.attnotnull,a.attidentity,a.attgenerated,pg_get_expr(d.adbin,d.adrelid),a.attacl::text)
 FROM rels r JOIN pg_attribute a ON a.attrelid=r.oid LEFT JOIN pg_attrdef d ON d.adrelid=a.attrelid AND d.adnum=a.attnum WHERE a.attnum>0 AND NOT a.attisdropped
 UNION ALL
 SELECT 'constraints',r.ns||'.'||r.name||'.'||c.conname,jsonb_build_array(pg_get_constraintdef(c.oid),c.convalidated)
 FROM rels r JOIN pg_constraint c ON c.conrelid=r.oid
 UNION ALL
 SELECT 'indexes',r.ns||'.'||r.name||'.'||i.relname,jsonb_build_array(pg_get_indexdef(i.oid),x.indisvalid,x.indisready)
 FROM rels r JOIN pg_index x ON x.indrelid=r.oid JOIN pg_class i ON i.oid=x.indexrelid
 UNION ALL
 SELECT 'routines',n.nspname||'.'||p.proname||'('||pg_get_function_identity_arguments(p.oid)||')',jsonb_build_array(pg_get_functiondef(p.oid),pg_get_userbyid(p.proowner),p.prosecdef,p.proacl::text)
 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname IN ('public','registry_private') AND p.prokind='f'
 UNION ALL
 SELECT 'policies',schemaname||'.'||tablename||'.'||policyname,jsonb_build_array(permissive,roles,cmd,qual,with_check)
 FROM pg_policies WHERE schemaname IN ('public','registry_private','storage')
 UNION ALL
 SELECT 'triggers',r.ns||'.'||r.name||'.'||t.tgname,jsonb_build_array(pg_get_triggerdef(t.oid),t.tgenabled)
 FROM rels r JOIN pg_trigger t ON t.tgrelid=r.oid WHERE NOT t.tgisinternal
 UNION ALL
 SELECT 'defaults',pg_get_userbyid(d.defaclrole)||':'||coalesce(n.nspname,'GLOBAL')||':'||d.defaclobjtype::text,jsonb_build_array(d.defaclacl::text)
 FROM pg_default_acl d LEFT JOIN pg_namespace n ON n.oid=d.defaclnamespace WHERE d.defaclnamespace=0 OR n.nspname IN ('public','registry_private','storage')
 UNION ALL
 SELECT 'role_rights',r.ns||'.'||r.name||':'||a.rolname,jsonb_build_array(has_table_privilege(a.oid,r.oid,'SELECT'),has_table_privilege(a.oid,r.oid,'INSERT'),has_table_privilege(a.oid,r.oid,'UPDATE'),has_table_privilege(a.oid,r.oid,'DELETE'),has_table_privilege(a.oid,r.oid,'TRUNCATE'),has_table_privilege(a.oid,r.oid,'TRIGGER'),has_table_privilege(a.oid,r.oid,'REFERENCES'),has_table_privilege(a.oid,r.oid,'MAINTAIN'),has_any_column_privilege(a.oid,r.oid,'INSERT'),has_any_column_privilege(a.oid,r.oid,'UPDATE'))
 FROM rels r CROSS JOIN pg_roles a WHERE r.relkind IN ('r','p','v','m') AND a.rolname IN ('anon','authenticated','service_role')
), digest AS (
 SELECT section,count(*)::int AS objects,encode(sha256(convert_to(jsonb_agg(jsonb_build_array(name,value) ORDER BY name COLLATE "C")::text,'UTF8')),'hex') AS sha256 FROM catalog GROUP BY section
)
SELECT current_setting('server_version_num') AS version, jsonb_agg(to_jsonb(digest) ORDER BY section) AS catalog_fingerprints FROM digest;
ROLLBACK;
