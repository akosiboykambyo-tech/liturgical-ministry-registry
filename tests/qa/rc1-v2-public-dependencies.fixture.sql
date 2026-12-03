-- Disposable same-stack fixture, production catalog columns/defaults/constraints observed 2026-12-03.
-- No production rows, personal identifiers, routine bodies or actual legacy email policy values.
-- Legacy actor predicates and absent obsolete routines are synthetic authorization fixtures.
BEGIN;
SET LOCAL search_path=public,pg_catalog;
DO $$ BEGIN IF current_database()<>'postgres' OR NOT EXISTS(SELECT 1 FROM registry_private.v2_disposable_fixture WHERE marker='synthetic-rc1-v2') OR to_regprocedure('public.registry_submit_registration_v2(uuid,jsonb)') IS NULL THEN RAISE EXCEPTION 'Hardened disposable fixture required'; END IF; END $$;
CREATE TABLE public."scanned_duplicates" (
  "id" uuid DEFAULT gen_random_uuid() NOT NULL,
  "group_key" text NOT NULL,
  "member_ids" text[] NOT NULL,
  "member_count" integer DEFAULT 1 NOT NULL,
  "resolved" boolean DEFAULT false NOT NULL,
  "resolution" text,
  "resolved_at" timestamp with time zone,
  "created_at" timestamp with time zone DEFAULT now() NOT NULL,
  CONSTRAINT "scanned_duplicates_group_key_key" UNIQUE (group_key),
  CONSTRAINT "scanned_duplicates_pkey" PRIMARY KEY (id)
);
CREATE TABLE public."renewal_review_items" (
  "id" uuid DEFAULT gen_random_uuid() NOT NULL,
  "submission_id" uuid NOT NULL,
  "source_filename" text NOT NULL,
  "source_position" integer NOT NULL,
  "first_name" text NOT NULL,
  "last_name" text NOT NULL,
  "parish" text NOT NULL,
  "ministry" text NOT NULL,
  "reason" text NOT NULL,
  "candidates" jsonb DEFAULT '[]'::jsonb NOT NULL,
  "status" text DEFAULT 'open'::text NOT NULL,
  "open_case_key" text GENERATED ALWAYS AS (
CASE
    WHEN (status = 'open'::text) THEN ((((((((lower(btrim(first_name)) || '|'::text) || lower(btrim(last_name))) || '|'::text) || lower(btrim(parish))) || '|'::text) || lower(btrim(ministry))) || '|'::text) || reason)
    ELSE NULL::text
END) STORED,
  "resolution" text,
  "resolution_notes" text,
  "created_by" uuid NOT NULL,
  "resolved_by" uuid,
  "created_at" timestamp with time zone DEFAULT now() NOT NULL,
  "resolved_at" timestamp with time zone,
  CONSTRAINT "renewal_review_items_candidates_check" CHECK ((jsonb_typeof(candidates) = 'array'::text)),
  CONSTRAINT "renewal_review_items_created_by_fkey" FOREIGN KEY (created_by) REFERENCES auth.users(id),
  CONSTRAINT "renewal_review_items_open_case_key_key" UNIQUE (open_case_key),
  CONSTRAINT "renewal_review_items_pkey" PRIMARY KEY (id),
  CONSTRAINT "renewal_review_items_reason_check" CHECK ((reason = ANY (ARRAY['multiple_exact_members'::text, 'missing_membership'::text, 'same_name_different_parish'::text, 'similar_name'::text, 'duplicate_csv_membership'::text, 'unmatched'::text]))),
  CONSTRAINT "renewal_review_items_resolution_check" CHECK ((resolution = ANY (ARRAY['member_verified'::text, 'ministry_assignment_verified'::text, 'registry_record_corrected'::text, 'csv_row_corrected'::text, 'duplicate_row'::text, 'no_action_required'::text, 'other'::text]))),
  CONSTRAINT "renewal_review_items_resolved_by_fkey" FOREIGN KEY (resolved_by) REFERENCES auth.users(id),
  CONSTRAINT "renewal_review_items_source_filename_check" CHECK (((length(source_filename) >= 1) AND (length(source_filename) <= 255))),
  CONSTRAINT "renewal_review_items_source_position_check" CHECK ((source_position >= 1)),
  CONSTRAINT "renewal_review_items_status_check" CHECK ((status = ANY (ARRAY['open'::text, 'resolved'::text, 'dismissed'::text]))),
  CONSTRAINT "renewal_review_items_submission_id_source_position_key" UNIQUE (submission_id, source_position),
  CONSTRAINT "resolved_has_decision" CHECK ((((status = 'open'::text) AND (resolution IS NULL) AND (resolution_notes IS NULL) AND (resolved_by IS NULL) AND (resolved_at IS NULL)) OR ((status = ANY (ARRAY['resolved'::text, 'dismissed'::text])) AND (resolution IS NOT NULL) AND (length(btrim(COALESCE(resolution_notes, ''::text))) >= 10) AND (resolved_by IS NOT NULL) AND (resolved_at IS NOT NULL))))
);
CREATE TABLE public."signatories" (
  "id" uuid DEFAULT gen_random_uuid() NOT NULL,
  "name" text NOT NULL,
  "title" text DEFAULT ''::text NOT NULL,
  "signature_url" text,
  "display_type" text DEFAULT 'static'::text NOT NULL,
  "ministry" text,
  "position_x" integer DEFAULT 60 NOT NULL,
  "position_y" integer DEFAULT 720 NOT NULL,
  "width" integer DEFAULT 150 NOT NULL,
  "is_active" boolean DEFAULT true NOT NULL,
  "sort_order" integer DEFAULT 0 NOT NULL,
  "created_at" timestamp with time zone DEFAULT now(),
  "updated_at" timestamp with time zone DEFAULT now(),
  "alignment" text DEFAULT 'left'::text NOT NULL,
  CONSTRAINT "signatories_alignment_check" CHECK ((alignment = ANY (ARRAY['left'::text, 'center'::text, 'right'::text]))),
  CONSTRAINT "signatories_display_type_check" CHECK ((display_type = ANY (ARRAY['static'::text, 'dynamic'::text]))),
  CONSTRAINT "signatories_pkey" PRIMARY KEY (id)
);
CREATE TABLE public."system_settings" (
  "key" character varying(50) NOT NULL,
  "value" jsonb NOT NULL,
  "is_default" boolean DEFAULT false,
  CONSTRAINT "system_settings_pkey" PRIMARY KEY (key)
);
CREATE TABLE public."public_reports" (
  "id" uuid DEFAULT gen_random_uuid() NOT NULL,
  "report_type" text NOT NULL,
  "subject" text NOT NULL,
  "details" text NOT NULL,
  "reporter_name" text NOT NULL,
  "reporter_email" text NOT NULL,
  "member_id" uuid,
  "registry_id" text,
  "status" text DEFAULT 'pending'::text NOT NULL,
  "created_at" timestamp with time zone DEFAULT now() NOT NULL,
  "reviewed_at" timestamp with time zone,
  "resolved_at" timestamp with time zone,
  CONSTRAINT "public_reports_member_id_fkey" FOREIGN KEY (member_id) REFERENCES members(id) ON DELETE SET NULL,
  CONSTRAINT "public_reports_pkey" PRIMARY KEY (id),
  CONSTRAINT "public_reports_report_type_check" CHECK ((report_type = ANY (ARRAY['record_detail'::text, 'authenticity'::text, 'renewal'::text, 'incident'::text, 'liturgy_assistance'::text, 'vestment_loan'::text, 'other'::text]))),
  CONSTRAINT "public_reports_status_check" CHECK ((status = ANY (ARRAY['pending'::text, 'reviewed'::text, 'resolved'::text, 'rejected'::text])))
);
CREATE TABLE public."name_correction_requests" (
  "id" uuid DEFAULT gen_random_uuid() NOT NULL,
  "member_id" uuid,
  "registry_id" text NOT NULL,
  "current_first_name" text,
  "current_last_name" text,
  "parish" text,
  "corrected_name" text NOT NULL,
  "requester_email" text NOT NULL,
  "supporting_details" text,
  "status" text DEFAULT 'pending'::text NOT NULL,
  "email_status" text DEFAULT 'pending'::text NOT NULL,
  "email_provider_id" text,
  "email_error" text,
  "created_at" timestamp with time zone DEFAULT now() NOT NULL,
  "reviewed_at" timestamp with time zone,
  "resolved_at" timestamp with time zone,
  CONSTRAINT "name_correction_requests_member_id_fkey" FOREIGN KEY (member_id) REFERENCES members(id) ON DELETE SET NULL,
  CONSTRAINT "name_correction_requests_pkey" PRIMARY KEY (id),
  CONSTRAINT "name_correction_requests_status_check" CHECK ((status = ANY (ARRAY['pending'::text, 'reviewed'::text, 'resolved'::text, 'rejected'::text])))
);
ALTER TABLE public."certificate_downloads" ENABLE ROW LEVEL SECURITY;
GRANT ALL ON public."certificate_downloads" TO anon,authenticated,service_role;
ALTER TABLE public."scanned_duplicates" ENABLE ROW LEVEL SECURITY;
GRANT ALL ON public."scanned_duplicates" TO anon,authenticated,service_role;
ALTER TABLE public."renewal_review_items" ENABLE ROW LEVEL SECURITY;
GRANT ALL ON public."renewal_review_items" TO anon,authenticated,service_role;
ALTER TABLE public."signatories" ENABLE ROW LEVEL SECURITY;
GRANT ALL ON public."signatories" TO anon,authenticated,service_role;
ALTER TABLE public."system_settings" ENABLE ROW LEVEL SECURITY;
GRANT ALL ON public."system_settings" TO anon,authenticated,service_role;
ALTER TABLE public."public_reports" ENABLE ROW LEVEL SECURITY;
GRANT ALL ON public."public_reports" TO anon,authenticated,service_role;
ALTER TABLE public."name_correction_requests" ENABLE ROW LEVEL SECURITY;
GRANT ALL ON public."name_correction_requests" TO anon,authenticated,service_role;
DROP POLICY qa_certificate_history_read ON public.certificate_downloads;
CREATE POLICY registry_admin_certificate_downloads ON public.certificate_downloads FOR ALL TO authenticated USING (auth.jwt()->>'email'='v2-launch-former-registry@local.invalid') WITH CHECK (auth.jwt()->>'email'='v2-launch-former-registry@local.invalid');
CREATE POLICY registry_admin_scanned_duplicates ON public.scanned_duplicates FOR ALL TO authenticated USING (auth.jwt()->>'email'='v2-launch-former-registry@local.invalid') WITH CHECK (auth.jwt()->>'email'='v2-launch-former-registry@local.invalid');
CREATE POLICY renewal_review_admin_read ON public.renewal_review_items FOR SELECT TO authenticated USING (auth.jwt()->>'email'='v2-launch-former-registry@local.invalid');
CREATE POLICY renewal_review_admin_insert ON public.renewal_review_items FOR INSERT TO authenticated WITH CHECK ((auth.jwt()->>'email'='v2-launch-former-registry@local.invalid') AND created_by=auth.uid());
CREATE POLICY renewal_review_admin_update ON public.renewal_review_items FOR UPDATE TO authenticated USING (auth.jwt()->>'email'='v2-launch-former-registry@local.invalid') WITH CHECK (auth.jwt()->>'email'='v2-launch-former-registry@local.invalid');
CREATE POLICY admin_full_access_signatories ON public.signatories FOR ALL TO authenticated USING (auth.jwt()->>'email'='v2-launch-former-registry@local.invalid') WITH CHECK (auth.jwt()->>'email'='v2-launch-former-registry@local.invalid');
CREATE POLICY public_read_signatories ON public.signatories FOR SELECT TO anon,authenticated USING(true);
CREATE POLICY rc1_prod_public_site_settings_select ON public.system_settings FOR SELECT TO anon,authenticated USING(key::text IN ('public_marquee','public_maintenance'));
CREATE POLICY rc1_prod_registry_admin_settings_all ON public.system_settings FOR ALL TO authenticated USING((SELECT public.registration_is_admin())) WITH CHECK((SELECT public.registration_is_admin()));
DO $qa$ BEGIN IF to_regprocedure('public.create_separate_member_from_flag(uuid)') IS NULL THEN EXECUTE 'CREATE FUNCTION public.create_separate_member_from_flag(uuid) RETURNS boolean LANGUAGE sql AS ''SELECT true'''; GRANT EXECUTE ON FUNCTION public.create_separate_member_from_flag(uuid) TO authenticated,service_role; END IF; END $qa$;
DO $qa$ BEGIN IF to_regprocedure('public.merge_duplicate_members(uuid,uuid[],text[])') IS NULL THEN EXECUTE 'CREATE FUNCTION public.merge_duplicate_members(uuid,uuid[],text[]) RETURNS boolean LANGUAGE sql AS ''SELECT true'''; GRANT EXECUTE ON FUNCTION public.merge_duplicate_members(uuid,uuid[],text[]) TO authenticated,service_role; END IF; END $qa$;
DO $qa$ BEGIN IF to_regprocedure('public.merge_incoming_duplicate(uuid,uuid)') IS NULL THEN EXECUTE 'CREATE FUNCTION public.merge_incoming_duplicate(uuid,uuid) RETURNS boolean LANGUAGE sql AS ''SELECT true'''; GRANT EXECUTE ON FUNCTION public.merge_incoming_duplicate(uuid,uuid) TO authenticated,service_role; END IF; END $qa$;
DO $qa$ BEGIN IF to_regprocedure('public.resolve_scanned_duplicate_merge(uuid)') IS NULL THEN EXECUTE 'CREATE FUNCTION public.resolve_scanned_duplicate_merge(uuid) RETURNS boolean LANGUAGE sql AS ''SELECT true'''; GRANT EXECUTE ON FUNCTION public.resolve_scanned_duplicate_merge(uuid) TO authenticated,service_role; END IF; END $qa$;
DO $qa$ BEGIN IF to_regprocedure('public.resolve_scanned_duplicate_separate(uuid)') IS NULL THEN EXECUTE 'CREATE FUNCTION public.resolve_scanned_duplicate_separate(uuid) RETURNS boolean LANGUAGE sql AS ''SELECT true'''; GRANT EXECUTE ON FUNCTION public.resolve_scanned_duplicate_separate(uuid) TO authenticated,service_role; END IF; END $qa$;
INSERT INTO public.system_settings(key,value,is_default) VALUES ('public_marquee','{"enabled":false}',false),('public_maintenance','{"enabled":false}',false),('private_qa_only','{"privateMarker":"DO-NOT-PUBLISH-SYNTHETIC"}',false),('certificate_template_qa','{"paper_size":"letter","orientation":"landscape","canvas_width":776,"canvas_height":600,"privateMarker":"DO-NOT-PUBLISH-SYNTHETIC","elements":[{"id":"synthetic","type":"text","text":"QA ONLY","x":10,"y":10,"privateMarker":"DO-NOT-PUBLISH-SYNTHETIC"}]}',true);
COMMIT;
