-- Representative certificate dependency and proposed private Storage access
-- policies for disposable QA. Not an exact complete Production catalog.
-- No Production or existing TEST execution.
BEGIN;
DO $$ BEGIN
 IF current_database()<>'postgres' OR NOT EXISTS(SELECT 1 FROM registry_private.v2_disposable_fixture WHERE marker='synthetic-rc1-v2')
 THEN RAISE EXCEPTION 'Disposable fixture required'; END IF;
 IF to_regclass('public.certificate_downloads') IS NOT NULL
 THEN RAISE EXCEPTION 'Unexpected existing certificate schema'; END IF;
 IF EXISTS(SELECT 1 FROM storage.buckets WHERE id='member-documents')
 THEN RAISE EXCEPTION 'Expected fresh synthetic document bucket'; END IF;
END $$;
CREATE TABLE public.certificate_downloads(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 member_id uuid REFERENCES public.members(id) ON DELETE CASCADE,
 member_ministry_id uuid REFERENCES public.member_ministries(id) ON DELETE SET NULL,
 ministry text NOT NULL,
 download_count integer NOT NULL CHECK(download_count>0),
 created_at timestamptz NOT NULL DEFAULT now(),
 updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX idx_cert_downloads_membership ON public.certificate_downloads(member_ministry_id) WHERE member_ministry_id IS NOT NULL;
ALTER TABLE public.certificate_downloads ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.certificate_downloads FROM PUBLIC,anon,authenticated,service_role;
GRANT SELECT ON public.certificate_downloads TO authenticated;
GRANT SELECT,INSERT,UPDATE ON public.certificate_downloads TO service_role;
GRANT SELECT ON public.members,public.member_ministries TO service_role;
CREATE POLICY qa_certificate_history_read ON public.certificate_downloads FOR SELECT TO authenticated USING ((SELECT public.registration_is_admin()));
-- Intentionally no UPDATE/DELETE policy for member-documents: attachments
-- may be created and read by current Registry administrators, never overwritten.
CREATE POLICY qa_member_documents_read ON storage.objects FOR SELECT TO authenticated USING (bucket_id='member-documents' AND (SELECT public.registration_is_admin()));
CREATE POLICY qa_member_documents_insert ON storage.objects FOR INSERT TO authenticated WITH CHECK (bucket_id='member-documents' AND (SELECT public.registration_is_admin()) AND name ~ '^attachments/[a-f0-9-]{36}\.(pdf|png|jpg)$');
COMMIT;
