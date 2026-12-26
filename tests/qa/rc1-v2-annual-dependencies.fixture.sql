-- Reconstruct the observed renewal/Storage dependency policy names and grants
-- on the already hardened local Supabase fixture. No production records.
BEGIN;
DO $$ BEGIN
 IF current_database()<>'postgres'
 OR NOT EXISTS (SELECT 1 FROM registry_private.v2_disposable_fixture WHERE marker='synthetic-rc1-v2')
 OR to_regprocedure('public.registry_submit_registration_v2(uuid,jsonb)') IS NULL
 THEN RAISE EXCEPTION 'Hardened local fixture required'; END IF;
END $$;
ALTER POLICY authenticated_select_recommendation_renewal_batches ON public.recommendation_renewal_batches RENAME TO pr55_active_admin_read_renewal_batches;
ALTER POLICY authenticated_select_recommendation_renewal_memberships ON public.recommendation_renewal_memberships RENAME TO pr55_active_admin_read_renewal_memberships;
GRANT ALL ON public.recommendation_renewal_batches,public.recommendation_renewal_memberships TO service_role;
GRANT UPDATE(notes) ON public.recommendation_renewal_batches TO service_role;
DROP POLICY qa_batch_letter_insert ON storage.objects;
DROP POLICY qa_member_documents_read ON storage.objects;
DROP POLICY qa_member_documents_insert ON storage.objects;
CREATE POLICY pr55_admin_documents_read ON storage.objects FOR SELECT TO authenticated USING (bucket_id='member-documents' AND (SELECT public.registration_is_admin()));
CREATE POLICY pr55_admin_documents_insert ON storage.objects FOR INSERT TO authenticated WITH CHECK (bucket_id='member-documents' AND (SELECT public.registration_is_admin()));
CREATE POLICY pr55_admin_documents_update ON storage.objects FOR UPDATE TO authenticated USING (bucket_id='member-documents' AND (SELECT public.registration_is_admin())) WITH CHECK (bucket_id='member-documents' AND (SELECT public.registration_is_admin()));
CREATE POLICY pr55_admin_documents_delete ON storage.objects FOR DELETE TO authenticated USING (bucket_id='member-documents' AND (SELECT public.registration_is_admin()));
COMMIT;
