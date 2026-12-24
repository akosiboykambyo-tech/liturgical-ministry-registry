-- REVIEW ONLY. Dependency authorization tranche; exact observed policy names
-- from authorized catalog-only Production inspection 2026-12-01.
-- DO NOT apply to any hosted project. Requires dedicated disposable fixture.
BEGIN;
SET LOCAL lock_timeout='3s';
SET LOCAL statement_timeout='30s';
DO $preflight$
BEGIN
 IF current_database()<>'lmr_v2_disposable'
 OR inet_server_addr() IS NOT NULL
 OR to_regclass('registry_private.v2_disposable_fixture') IS NULL
 THEN RAISE EXCEPTION 'Dedicated local fixture required'; END IF;
 IF NOT EXISTS(SELECT 1 FROM registry_private.v2_disposable_fixture WHERE marker='synthetic-rc1-v2')
 OR NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='service_role')
 OR current_setting('server_version_num')::int<170000
 THEN RAISE EXCEPTION 'Unexpected fixture state'; END IF;
 IF EXISTS (
  WITH expected(tablename,policyname,cmd) AS (VALUES
   ('certificate_downloads','registry_admin_certificate_downloads','ALL'),
   ('scanned_duplicates','registry_admin_scanned_duplicates','ALL'),
   ('renewal_review_items','renewal_review_admin_insert','INSERT'),
   ('renewal_review_items','renewal_review_admin_read','SELECT'),
   ('renewal_review_items','renewal_review_admin_update','UPDATE'),
   ('signatories','admin_full_access_signatories','ALL'),
   ('signatories','public_read_signatories','SELECT'),
   ('system_settings','rc1_prod_public_site_settings_select','SELECT'),
   ('system_settings','rc1_prod_registry_admin_settings_all','ALL')),
  observed AS (SELECT tablename::text,policyname::text,cmd FROM pg_policies WHERE schemaname='public' AND tablename IN ('certificate_downloads','scanned_duplicates','renewal_review_items','signatories','system_settings','name_correction_requests','public_reports'))
  SELECT * FROM ((SELECT * FROM expected EXCEPT SELECT * FROM observed)
   UNION ALL (SELECT * FROM observed EXCEPT SELECT * FROM expected)) delta
 ) THEN RAISE EXCEPTION 'Unexpected dependent policy inventory'; END IF;
END $preflight$;
-- Remove direct and column-level privileges, then regrant only the client
-- operations actually required by the restricted launch. Preserve service
-- operations needed by current HTTP handlers, but never destructive history.
DO $acl$
DECLARE t text; r text; cols text;
BEGIN
 FOREACH t IN ARRAY ARRAY['certificate_downloads','scanned_duplicates','renewal_review_items','signatories','system_settings','name_correction_requests','public_reports'] LOOP
  IF NOT EXISTS(SELECT 1 FROM pg_class c WHERE c.oid=format('public.%I',t)::regclass AND c.relkind='r' AND c.relrowsecurity) THEN
   RAISE EXCEPTION 'Expected RLS-enabled base table: %',t;
  END IF;
  SELECT string_agg(quote_ident(attname),',' ORDER BY attnum) INTO cols FROM pg_attribute
   WHERE attrelid=format('public.%I',t)::regclass AND attnum>0 AND NOT attisdropped;
  FOREACH r IN ARRAY ARRAY['PUBLIC','anon','authenticated'] LOOP
   EXECUTE format('REVOKE ALL PRIVILEGES ON TABLE public.%I FROM %s',t,r);
   EXECUTE format('REVOKE ALL PRIVILEGES (%s) ON TABLE public.%I FROM %s',cols,t,r);
  END LOOP;
  EXECUTE format('REVOKE TRUNCATE,TRIGGER,REFERENCES,MAINTAIN ON TABLE public.%I FROM service_role',t);
  EXECUTE format('REVOKE REFERENCES (%s) ON TABLE public.%I FROM service_role',cols,t);
 END LOOP;
END $acl$;

DROP POLICY registry_admin_certificate_downloads ON public.certificate_downloads;
CREATE POLICY v2_certificate_history_read ON public.certificate_downloads FOR SELECT TO authenticated
 USING ((SELECT public.registration_is_admin()));
GRANT SELECT ON public.certificate_downloads TO authenticated;
-- The existing certificate allocator is invoker-security, needs these grants.
REVOKE ALL ON public.certificate_downloads FROM service_role;
GRANT SELECT,INSERT,UPDATE ON public.certificate_downloads TO service_role;

DROP POLICY registry_admin_scanned_duplicates ON public.scanned_duplicates;
CREATE POLICY v2_scanned_history_read ON public.scanned_duplicates FOR SELECT TO authenticated
 USING ((SELECT public.registration_is_admin()));
GRANT SELECT ON public.scanned_duplicates TO authenticated;
REVOKE ALL ON public.scanned_duplicates FROM service_role;
GRANT SELECT ON public.scanned_duplicates TO service_role;

DROP POLICY renewal_review_admin_read ON public.renewal_review_items;
DROP POLICY renewal_review_admin_insert ON public.renewal_review_items;
DROP POLICY renewal_review_admin_update ON public.renewal_review_items;
CREATE POLICY v2_renewal_exception_read ON public.renewal_review_items FOR SELECT TO authenticated
 USING ((SELECT public.registration_is_admin()));
CREATE POLICY v2_renewal_exception_insert ON public.renewal_review_items FOR INSERT TO authenticated
 WITH CHECK ((SELECT public.registration_is_admin()) AND created_by=(SELECT auth.uid()) AND status='open'
  AND resolution IS NULL AND resolution_notes IS NULL AND resolved_by IS NULL AND resolved_at IS NULL);
CREATE POLICY v2_renewal_exception_update ON public.renewal_review_items FOR UPDATE TO authenticated
 USING ((SELECT public.registration_is_admin()) AND status='open')
 WITH CHECK ((SELECT public.registration_is_admin()) AND status IN ('resolved','dismissed')
  AND resolved_by=(SELECT auth.uid()) AND resolved_at IS NOT NULL AND resolution IS NOT NULL
  AND length(btrim(coalesce(resolution_notes,'')))>=10);
GRANT SELECT ON public.renewal_review_items TO authenticated;
GRANT INSERT(submission_id,source_filename,source_position,first_name,last_name,parish,ministry,reason,candidates,created_by)
 ON public.renewal_review_items TO authenticated;
GRANT UPDATE(status,resolution,resolution_notes,resolved_by,resolved_at) ON public.renewal_review_items TO authenticated;
REVOKE DELETE ON public.renewal_review_items FROM service_role;
-- No new identity adjudication capability; this is an administrative renewal
-- exception ledger only. Existing immutability trigger must remain installed.

DROP POLICY admin_full_access_signatories ON public.signatories;
CREATE POLICY v2_signatories_admin_all ON public.signatories FOR ALL TO authenticated
 USING ((SELECT public.registration_is_admin())) WITH CHECK ((SELECT public.registration_is_admin()));
-- Existing public signatory read and key-restricted public settings policies
-- deliberately retained; current certificate editor still uses CRUD.
GRANT SELECT ON public.signatories,public.system_settings TO anon;
GRANT SELECT,INSERT,UPDATE,DELETE ON public.signatories,public.system_settings TO authenticated;
-- Public reports/corrections use the server-only path. No browser grants.
REVOKE DELETE ON public.name_correction_requests,public.public_reports FROM service_role;

-- Disable only the observed obsolete terminal duplicate operations. Preserve
-- definitions/dependencies for forensic review; never drop them or re-enable
-- a legacy identity path after v2 admits a valid identical-name record.
REVOKE ALL ON FUNCTION public.create_separate_member_from_flag(uuid) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.merge_duplicate_members(uuid,uuid[],text[]) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.merge_incoming_duplicate(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.resolve_scanned_duplicate_merge(uuid) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.resolve_scanned_duplicate_separate(uuid) FROM PUBLIC,anon,authenticated,service_role;

DO $verify$
DECLARE t text; r text; p text; f text;
BEGIN
 FOREACH t IN ARRAY ARRAY['certificate_downloads','scanned_duplicates','renewal_review_items','signatories','system_settings','name_correction_requests','public_reports'] LOOP
  FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
   FOREACH p IN ARRAY ARRAY['TRUNCATE','TRIGGER','REFERENCES','MAINTAIN'] LOOP
    IF has_table_privilege(r,format('public.%I',t),p) THEN RAISE EXCEPTION 'Residual table privilege: % % %',t,r,p; END IF;
   END LOOP;
   IF has_any_column_privilege(r,format('public.%I',t),'REFERENCES') THEN RAISE EXCEPTION 'Residual column references: % %',t,r; END IF;
  END LOOP;
 END LOOP;
 FOREACH t IN ARRAY ARRAY['certificate_downloads','scanned_duplicates','name_correction_requests','public_reports'] LOOP
  FOREACH r IN ARRAY ARRAY['anon','authenticated'] LOOP
   FOREACH p IN ARRAY ARRAY['INSERT','UPDATE','DELETE'] LOOP
    IF has_table_privilege(r,format('public.%I',t),p) THEN RAISE EXCEPTION 'Residual write privilege: % % %',t,r,p; END IF;
   END LOOP;
   IF has_any_column_privilege(r,format('public.%I',t),'INSERT') OR has_any_column_privilege(r,format('public.%I',t),'UPDATE') THEN
    RAISE EXCEPTION 'Residual column write: % %',t,r;
   END IF;
  END LOOP;
 END LOOP;
 FOREACH f IN ARRAY ARRAY['public.create_separate_member_from_flag(uuid)','public.merge_duplicate_members(uuid,uuid[],text[])','public.merge_incoming_duplicate(uuid,uuid)','public.resolve_scanned_duplicate_merge(uuid)','public.resolve_scanned_duplicate_separate(uuid)'] LOOP
  FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
   IF has_function_privilege(r,f,'EXECUTE') THEN RAISE EXCEPTION 'Legacy execute remains: % %',f,r; END IF;
  END LOOP;
 END LOOP;
 IF has_column_privilege('authenticated','public.renewal_review_items','first_name','UPDATE')
 OR NOT has_column_privilege('authenticated','public.renewal_review_items','resolution_notes','UPDATE')
 OR has_any_column_privilege('anon','public.name_correction_requests','SELECT')
 OR has_any_column_privilege('authenticated','public.public_reports','SELECT')
 THEN RAISE EXCEPTION 'Unexpected exception or report access'; END IF;
END $verify$;
COMMIT;
