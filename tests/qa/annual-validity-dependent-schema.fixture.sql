-- Add durable parish/ministry batch recommendation renewal history and a
-- transactional RPC that renews exact member_ministries rows.
--
-- The uploaded recommendation letter may be shared by many membership rows.
-- Individual membership history is snapshotted here before each renewal.

BEGIN;

CREATE TABLE IF NOT EXISTS public.recommendation_renewal_batches (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  parish text NOT NULL,
  ministry text,
  document_url text NOT NULL,
  document_uploaded_at timestamptz NOT NULL DEFAULT now(),
  renewal_date date NOT NULL,
  next_renewal_date date NOT NULL,
  notes text,
  processed_by uuid,
  processed_at timestamptz NOT NULL DEFAULT now(),
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT recommendation_renewal_batches_dates_check
    CHECK (next_renewal_date >= renewal_date)
);

CREATE INDEX IF NOT EXISTS idx_recommendation_renewal_batches_parish
  ON public.recommendation_renewal_batches (parish);

CREATE INDEX IF NOT EXISTS idx_recommendation_renewal_batches_ministry
  ON public.recommendation_renewal_batches (ministry)
  WHERE ministry IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_recommendation_renewal_batches_processed_at
  ON public.recommendation_renewal_batches (processed_at DESC);

CREATE TABLE IF NOT EXISTS public.recommendation_renewal_memberships (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  batch_id uuid NOT NULL
    REFERENCES public.recommendation_renewal_batches(id) ON DELETE CASCADE,
  member_ministry_id uuid
    REFERENCES public.member_ministries(id) ON DELETE SET NULL,
  member_id uuid
    REFERENCES public.members(id) ON DELETE SET NULL,
  member_uid text NOT NULL,
  member_name text NOT NULL,
  parish text NOT NULL,
  ministry text NOT NULL,
  previous_status varchar(30),
  previous_start_date date,
  previous_expiration_date date,
  previous_renewal_date date,
  previous_document_url text,
  result_status varchar(30) NOT NULL DEFAULT 'Renewed'
    CHECK (result_status IN ('Pending Verification', 'New', 'Renewed', 'Inactive')),
  result_expiration_date date NOT NULL,
  result_renewal_date date NOT NULL,
  result_document_url text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT recommendation_renewal_memberships_previous_status_check
    CHECK (
      previous_status IS NULL OR
      previous_status IN ('Pending Verification', 'New', 'Renewed', 'Inactive')
    )
);

CREATE UNIQUE INDEX IF NOT EXISTS idx_recommendation_renewal_memberships_batch_membership
  ON public.recommendation_renewal_memberships (batch_id, member_ministry_id)
  WHERE member_ministry_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_recommendation_renewal_memberships_batch_id
  ON public.recommendation_renewal_memberships (batch_id);

CREATE INDEX IF NOT EXISTS idx_recommendation_renewal_memberships_member_id
  ON public.recommendation_renewal_memberships (member_id)
  WHERE member_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_recommendation_renewal_memberships_member_ministry_id
  ON public.recommendation_renewal_memberships (member_ministry_id)
  WHERE member_ministry_id IS NOT NULL;

ALTER TABLE public.recommendation_renewal_batches ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.recommendation_renewal_memberships ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "authenticated_select_recommendation_renewal_batches"
  ON public.recommendation_renewal_batches;

CREATE POLICY "authenticated_select_recommendation_renewal_batches"
ON public.recommendation_renewal_batches
FOR SELECT
TO authenticated
USING (public.registration_is_admin());

DROP POLICY IF EXISTS "authenticated_select_recommendation_renewal_memberships"
  ON public.recommendation_renewal_memberships;

CREATE POLICY "authenticated_select_recommendation_renewal_memberships"
ON public.recommendation_renewal_memberships
FOR SELECT
TO authenticated
USING (public.registration_is_admin());


GRANT SELECT ON public.recommendation_renewal_batches,public.recommendation_renewal_memberships TO authenticated;
GRANT SELECT ON public.members,public.member_ministries TO service_role;
CREATE POLICY qa_batch_letter_insert ON storage.objects FOR INSERT TO authenticated WITH CHECK (bucket_id='member-documents' AND public.registration_is_admin() AND name ~ '^batch-renewals/[a-f0-9-]{36}/recommendation-letter\.(pdf|png|jpg|jpeg|webp)$');
COMMIT;
