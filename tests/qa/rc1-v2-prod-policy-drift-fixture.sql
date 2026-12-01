-- Synthetic reconstruction of observed policy shapes, NOT actual Production identities.
-- Applied only at end of disposable signed test sequence.
BEGIN;
DO $$ BEGIN
 IF current_database()<>'postgres' OR NOT EXISTS(SELECT 1 FROM registry_private.v2_disposable_fixture WHERE marker='synthetic-rc1-v2')
 THEN RAISE EXCEPTION 'Local synthetic fixture required'; END IF;
END $$;
DROP POLICY qa_admin_batches_read ON public.import_batches;
CREATE POLICY delete_import_batches ON public.import_batches FOR DELETE TO authenticated USING(true);
CREATE POLICY insert_import_batches ON public.import_batches FOR INSERT TO authenticated WITH CHECK(true);
CREATE POLICY select_import_batches ON public.import_batches FOR SELECT TO authenticated USING(true);
CREATE POLICY update_import_batches ON public.import_batches FOR UPDATE TO authenticated USING(true) WITH CHECK(true);
CREATE POLICY "Allow admin log management" ON public.audit_logs FOR ALL TO authenticated USING((auth.jwt()->>'email')='v2-parity-former@local.invalid') WITH CHECK((auth.jwt()->>'email')='v2-parity-former@local.invalid');
CREATE POLICY admin_full_access_audit_logs ON public.audit_logs FOR ALL TO authenticated USING((auth.jwt()->>'email')='v2-parity-former@local.invalid') WITH CHECK((auth.jwt()->>'email')='v2-parity-former@local.invalid');
CREATE POLICY "Allow admin duplicate management" ON public.duplicate_flags FOR ALL TO authenticated USING((auth.jwt()->>'email')='v2-parity-former@local.invalid') WITH CHECK((auth.jwt()->>'email')='v2-parity-former@local.invalid');
CREATE POLICY admin_full_access_duplicate_flags ON public.duplicate_flags FOR ALL TO authenticated USING((auth.jwt()->>'email')='v2-parity-former@local.invalid') WITH CHECK((auth.jwt()->>'email')='v2-parity-former@local.invalid');
-- Reintroduce observed read grants only; hardened destructive grants remain revoked.
GRANT SELECT ON public.import_batches,public.audit_logs,public.duplicate_flags TO authenticated;
COMMIT;
