-- REVIEW ONLY. Observed Production renewal history and member-documents policy
-- names, 2026-12-03. Disposable local hardened v2 fixture only. No hosted apply.
BEGIN;
SET LOCAL lock_timeout='3s';
SET LOCAL statement_timeout='30s';
DO $preflight$
BEGIN
 IF current_database()<>'postgres'
 OR NOT EXISTS (SELECT 1 FROM registry_private.v2_disposable_fixture WHERE marker='synthetic-rc1-v2')
 OR to_regprocedure('public.registry_submit_registration_v2(uuid,jsonb)') IS NULL
 THEN RAISE EXCEPTION 'Hardened disposable local fixture required'; END IF;
 IF EXISTS (
  WITH expected(s,t,p,c) AS (VALUES
    ('public','recommendation_renewal_batches','pr55_active_admin_read_renewal_batches','SELECT'),
    ('public','recommendation_renewal_memberships','pr55_active_admin_read_renewal_memberships','SELECT'),
    ('storage','objects','pr55_admin_documents_read','SELECT'),
    ('storage','objects','pr55_admin_documents_insert','INSERT'),
    ('storage','objects','pr55_admin_documents_update','UPDATE'),
    ('storage','objects','pr55_admin_documents_delete','DELETE')),
  observed AS (SELECT schemaname::text,tablename::text,policyname::text,cmd FROM pg_policies
   WHERE (schemaname='public' AND tablename IN ('recommendation_renewal_batches','recommendation_renewal_memberships'))
   OR (schemaname='storage' AND tablename='objects' AND (qual LIKE '%member-documents%' OR with_check LIKE '%member-documents%')))
  SELECT * FROM ((SELECT * FROM expected EXCEPT SELECT * FROM observed)
    UNION ALL (SELECT * FROM observed EXCEPT SELECT * FROM expected)) delta
 ) THEN RAISE EXCEPTION 'Unexpected renewal or member-documents policy inventory'; END IF;
END $preflight$;

-- Renewal history can be appended only through existing authorized definer RPC.
-- Preserve service read for controlled server operations; no client/service direct writes.
DO $acl$
DECLARE t text; r text; cols text;
BEGIN
 FOREACH t IN ARRAY ARRAY['recommendation_renewal_batches','recommendation_renewal_memberships'] LOOP
  IF NOT EXISTS(SELECT 1 FROM pg_class WHERE oid=format('public.%I',t)::regclass AND relrowsecurity)
  THEN RAISE EXCEPTION 'Expected RLS-enabled history table: %',t; END IF;
  SELECT string_agg(quote_ident(attname),',' ORDER BY attnum) INTO cols FROM pg_attribute
   WHERE attrelid=format('public.%I',t)::regclass AND attnum>0 AND NOT attisdropped;
  FOREACH r IN ARRAY ARRAY['PUBLIC','anon','authenticated','service_role'] LOOP
   EXECUTE format('REVOKE ALL PRIVILEGES ON TABLE public.%I FROM %s',t,r);
   EXECUTE format('REVOKE ALL PRIVILEGES (%s) ON TABLE public.%I FROM %s',cols,t,r);
  END LOOP;
  EXECUTE format('GRANT SELECT ON TABLE public.%I TO authenticated,service_role',t);
 END LOOP;
END $acl$;

-- Existing admin-only read stays intact. Browser uploads are insert-only,
-- scoped to independent letters or the exact batch folder; no replacement/deletion.
DROP POLICY pr55_admin_documents_insert ON storage.objects;
DROP POLICY pr55_admin_documents_update ON storage.objects;
DROP POLICY pr55_admin_documents_delete ON storage.objects;
CREATE POLICY v2_member_documents_insert ON storage.objects FOR INSERT TO authenticated
 WITH CHECK (bucket_id='member-documents' AND (SELECT public.registration_is_admin())
   AND (name ~ '^attachments/[a-f0-9-]{36}\.(pdf|png|jpg)$'
     OR name ~ '^batch-renewals/[a-f0-9-]{36}/recommendation-letter\.(pdf|png|jpg|jpeg|webp)$'));

DO $verify$
DECLARE t text; r text; p text;
BEGIN
 FOREACH t IN ARRAY ARRAY['recommendation_renewal_batches','recommendation_renewal_memberships'] LOOP
  FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
   FOREACH p IN ARRAY ARRAY['INSERT','UPDATE','DELETE','TRUNCATE','TRIGGER','REFERENCES','MAINTAIN'] LOOP
    IF has_table_privilege(r,format('public.%I',t),p) THEN RAISE EXCEPTION 'Residual renewal-history privilege: % % %',t,r,p; END IF;
   END LOOP;
   FOREACH p IN ARRAY ARRAY['INSERT','UPDATE','REFERENCES'] LOOP
    IF has_any_column_privilege(r,format('public.%I',t),p) THEN RAISE EXCEPTION 'Residual renewal-history column privilege: % % %',t,r,p; END IF;
   END LOOP;
  END LOOP;
  IF has_any_column_privilege('anon',format('public.%I',t),'SELECT') OR NOT has_table_privilege('authenticated',format('public.%I',t),'SELECT')
  THEN RAISE EXCEPTION 'Unexpected history read scope: %',t; END IF;
 END LOOP;
END $verify$;
NOTIFY pgrst, 'reload schema';
COMMIT;
