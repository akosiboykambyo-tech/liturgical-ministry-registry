-- REVIEW ONLY: targeted Production-policy parity rehearsal.
-- Exact observed policy names on 2026-12-01. Synthetic disposable only.
-- No data rewrite; no production deployment or role binding.
BEGIN;
DO $guard$
BEGIN
 IF current_database()<>'lmr_v2_disposable'
 OR to_regclass('registry_private.v2_disposable_fixture') IS NULL
 THEN RAISE EXCEPTION 'Disposable fixture required'; END IF;
 IF NOT EXISTS(SELECT 1 FROM registry_private.v2_disposable_fixture WHERE marker='synthetic-rc1-v2')
 OR to_regprocedure('public.registry_submit_registration_v2(uuid,jsonb)') IS NULL
 THEN RAISE EXCEPTION 'Hardened fixture required'; END IF;
 IF EXISTS(
  WITH expected(tablename,policyname,cmd) AS (VALUES
   ('import_batches','delete_import_batches','DELETE'),
   ('import_batches','insert_import_batches','INSERT'),
   ('import_batches','select_import_batches','SELECT'),
   ('import_batches','update_import_batches','UPDATE'),
   ('audit_logs','Allow admin log management','ALL'),
   ('audit_logs','admin_full_access_audit_logs','ALL'),
   ('duplicate_flags','Allow admin duplicate management','ALL'),
   ('duplicate_flags','admin_full_access_duplicate_flags','ALL')),
  observed AS (SELECT tablename::text,policyname::text,cmd FROM pg_policies
   WHERE schemaname='public' AND tablename IN ('import_batches','audit_logs','duplicate_flags'))
  SELECT * FROM ((SELECT * FROM expected EXCEPT SELECT * FROM observed)
   UNION ALL (SELECT * FROM observed EXCEPT SELECT * FROM expected)) delta
 ) THEN RAISE EXCEPTION 'Unexpected policy inventory; stop and review'; END IF;
END $guard$;
DO $repair$
DECLARE t text; p record; cols text; role_sql text;
BEGIN
 FOREACH t IN ARRAY ARRAY['import_batches','audit_logs','duplicate_flags'] LOOP
  FOR p IN SELECT policyname FROM pg_policies WHERE schemaname='public' AND tablename=t LOOP
   EXECUTE format('DROP POLICY %I ON public.%I',p.policyname,t);
  END LOOP;
  EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY',t);
  SELECT string_agg(quote_ident(attname),',' ORDER BY attnum) INTO cols
  FROM pg_attribute WHERE attrelid=format('public.%I',t)::regclass AND attnum>0 AND NOT attisdropped;
  FOREACH role_sql IN ARRAY ARRAY['PUBLIC','anon','authenticated'] LOOP
   EXECUTE format('REVOKE ALL PRIVILEGES ON TABLE public.%I FROM %s',t,role_sql);
   EXECUTE format('REVOKE ALL PRIVILEGES (%s) ON TABLE public.%I FROM %s',cols,t,role_sql);
  END LOOP;
  EXECUTE format('GRANT SELECT ON TABLE public.%I TO authenticated',t);
  EXECUTE format('CREATE POLICY rc1_v2_live_registry_read ON public.%I FOR SELECT TO authenticated USING ((SELECT public.registration_is_admin()))',t);
 END LOOP;
END $repair$;
DO $verify$
DECLARE t regclass; r text; p text;
BEGIN
 FOREACH t IN ARRAY ARRAY['public.import_batches'::regclass,'public.audit_logs'::regclass,'public.duplicate_flags'::regclass] LOOP
  FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
   FOREACH p IN ARRAY ARRAY['INSERT','UPDATE','DELETE','TRUNCATE','TRIGGER','REFERENCES'] LOOP
    IF has_table_privilege(r,t,p) THEN RAISE EXCEPTION 'Residual write privilege: % % %',t,r,p; END IF;
   END LOOP;
   FOREACH p IN ARRAY ARRAY['INSERT','UPDATE','REFERENCES'] LOOP
    IF has_any_column_privilege(r,t,p) THEN RAISE EXCEPTION 'Residual column privilege: % % %',t,r,p; END IF;
   END LOOP;
  END LOOP;
  IF has_any_column_privilege('anon',t,'SELECT') OR NOT has_table_privilege('authenticated',t,'SELECT')
  THEN RAISE EXCEPTION 'Read scope mismatch: %',t; END IF;
 END LOOP;
END $verify$;
COMMIT;
