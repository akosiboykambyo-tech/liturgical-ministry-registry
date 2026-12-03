-- Exact function definitions and EXECUTE grants read from production catalog, 2026-12-03.
-- No production row data, credentials or personal identifiers. Local disposable QA only.
DO $$ BEGIN
 IF current_database() <> 'postgres' OR NOT EXISTS(SELECT 1 FROM registry_private.v2_disposable_fixture WHERE marker='synthetic-rc1-v2')
 THEN RAISE EXCEPTION 'NO-GO: disposable local annual-validity fixture required'; END IF;
END $$;
CREATE OR REPLACE FUNCTION public.allocate_certificate_issuance(p_registry_id text, p_member_ministry_id uuid)
 RETURNS TABLE(issuance_number integer, reprint_suffix text)
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
  v_member_id uuid;
  v_ministry text;
  v_status text;
  v_expiration_date date;
  v_count integer;
BEGIN
  -- Validate input.
  IF p_registry_id IS NULL
     OR length(btrim(p_registry_id)) < 1
     OR length(p_registry_id) > 50
     OR p_member_ministry_id IS NULL
  THEN
    RAISE EXCEPTION 'Invalid certificate request'
      USING ERRCODE = '22023';
  END IF;

  -- Verify that the Registry ID corresponds to
  -- the specified member ministry.
  SELECT
    m.id,
    mm.ministry,
    mm.status,
    mm.expiration_date
  INTO
    v_member_id,
    v_ministry,
    v_status,
    v_expiration_date
  FROM public.members AS m
  JOIN public.member_ministries AS mm
    ON mm.member_id = m.id
  WHERE m.uid = upper(btrim(p_registry_id))
    AND mm.id = p_member_ministry_id;

  IF v_member_id IS NULL THEN
    RAISE EXCEPTION 'Certificate record not found'
      USING ERRCODE = '22023';
  END IF;

  -- Match the website's certificate eligibility rules.
  IF v_status NOT IN ('New', 'Renewed')
     OR (
       v_expiration_date IS NOT NULL
       AND v_expiration_date <=
           (CURRENT_DATE + 30)
     )
  THEN
    RAISE EXCEPTION 'Certificate is not eligible for issuance'
      USING ERRCODE = '22023';
  END IF;

  -- Allocate the next issuance number atomically.
  --
  -- The first successful allocation is number 1.
  -- Subsequent allocations receive numbers 2, 3, etc.
  --
  -- This uses the existing unique partial index
  -- idx_cert_downloads_membership.

  INSERT INTO public.certificate_downloads (
    member_id,
    member_ministry_id,
    ministry,
    download_count,
    created_at,
    updated_at
  )
  VALUES (
    v_member_id,
    p_member_ministry_id,
    v_ministry,
    1,
    now(),
    now()
  )
  ON CONFLICT (member_ministry_id)
    WHERE member_ministry_id IS NOT NULL
  DO UPDATE SET
    download_count =
      public.certificate_downloads.download_count + 1,
    updated_at = now()
  RETURNING download_count INTO v_count;

  RETURN QUERY
  SELECT
    v_count,
    CASE
      WHEN v_count = 1 THEN ''::text
      ELSE '-R' || v_count::text
    END;
END;
$function$;

CREATE OR REPLACE FUNCTION public.check_renewal_admin_access()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_actor uuid := auth.uid();
BEGIN
 IF v_actor IS NULL THEN
   RAISE EXCEPTION 'Administrator access required' USING ERRCODE='42501';
 END IF;
 PERFORM 1 FROM registry_private.registration_administrators a
 WHERE a.user_id=v_actor AND a.active AND a.revoked_at IS NULL FOR SHARE;
 IF NOT FOUND THEN
   RAISE EXCEPTION 'Administrator access required' USING ERRCODE='42501';
 END IF;
END;
$function$;

CREATE OR REPLACE FUNCTION public.process_recommendation_renewal_batch(p_batch_id uuid, p_parish text, p_ministry text, p_document_url text, p_renewal_date date, p_next_renewal_date date, p_membership_ids uuid[], p_notes text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
 v_now timestamptz := transaction_timestamp();
 v_today date := (transaction_timestamp() AT TIME ZONE 'Asia/Manila')::date;
 v_expires date;
 v_actor uuid := auth.uid();
 v_ids uuid[];
 v_expected int;
 v_locked int;
 v_in_scope int;
BEGIN
 PERFORM public.check_renewal_admin_access();

 IF p_batch_id IS NULL
    OR NULLIF(btrim(p_parish),'') IS NULL
    OR NULLIF(btrim(p_document_url),'') IS NULL
    OR p_renewal_date IS NULL
    OR p_next_renewal_date IS NULL
 THEN RAISE EXCEPTION 'Invalid renewal batch parameters' USING ERRCODE='22023';
 END IF;

 -- An administrative batch date may be historical (e.g. a letter received
 -- earlier); future dates must not activate validity before the event.
 IF p_renewal_date > v_today THEN
  RAISE EXCEPTION 'Future-dated renewal is not permitted' USING ERRCODE='22023';
 END IF;

 v_expires := (p_renewal_date + INTERVAL '1 year')::date;
 IF p_next_renewal_date IS DISTINCT FROM v_expires THEN
  RAISE EXCEPTION 'Renewal expires exactly one calendar year after renewal date'
    USING ERRCODE='22023';
 END IF;

 IF p_membership_ids IS NULL OR cardinality(p_membership_ids)=0
    OR cardinality(p_membership_ids)>100
    OR array_position(p_membership_ids,NULL) IS NOT NULL THEN
   RAISE EXCEPTION 'Choose one to one hundred distinct assignments'
    USING ERRCODE='22023';
 END IF;
 SELECT array_agg(DISTINCT id ORDER BY id) INTO v_ids
 FROM unnest(p_membership_ids) AS u(id);
 v_expected:=cardinality(v_ids);
 IF v_expected<>cardinality(p_membership_ids) THEN
   RAISE EXCEPTION 'Duplicate assignment identifiers'
     USING ERRCODE='22023';
 END IF;

 -- Lock parent members before selected assignments, in consistent order,
 -- to serialize against atomic verification and concurrent batch renewals.
 PERFORM 1 FROM public.members m
 WHERE m.id IN (
  SELECT mm.member_id FROM public.member_ministries mm WHERE mm.id=ANY(v_ids)
 ) ORDER BY m.id FOR UPDATE;

 PERFORM 1 FROM public.member_ministries mm
 WHERE mm.id=ANY(v_ids) ORDER BY mm.id FOR UPDATE;
 GET DIAGNOSTICS v_locked=ROW_COUNT;
 IF v_locked<>v_expected THEN
   RAISE EXCEPTION 'Some assignments no longer exist' USING ERRCODE='22023';
 END IF;

 SELECT count(*) INTO v_in_scope
 FROM public.member_ministries mm
 JOIN public.members m ON m.id=mm.member_id
 WHERE mm.id=ANY(v_ids) AND m.parish=btrim(p_parish)
   AND (NULLIF(btrim(p_ministry),'') IS NULL OR mm.ministry=btrim(p_ministry))
   AND mm.status IN ('New','Renewed');
 IF v_in_scope<>v_expected THEN
  RAISE EXCEPTION 'Assignment outside parish/ministry scope or not yet verified'
    USING ERRCODE='22023';
 END IF;

 INSERT INTO public.recommendation_renewal_batches(
  id,parish,ministry,document_url,document_uploaded_at,renewal_date,
  next_renewal_date,notes,processed_by,processed_at)
 VALUES(p_batch_id,btrim(p_parish),NULLIF(btrim(p_ministry),''),
        p_document_url,v_now,p_renewal_date,v_expires,
        NULLIF(btrim(p_notes),''),v_actor,v_now);

 INSERT INTO public.recommendation_renewal_memberships(
  batch_id,member_ministry_id,member_id,member_uid,member_name,parish,ministry,
  previous_status,previous_start_date,previous_expiration_date,
  previous_renewal_date,previous_document_url,
  result_status,result_expiration_date,result_renewal_date,result_document_url)
 SELECT p_batch_id,mm.id,m.id,m.uid,
        btrim(concat_ws(' ',m.first_name,m.last_name)),m.parish,mm.ministry,
        mm.status,mm.start_date,mm.expiration_date,mm.renewal_date,mm.document_url,
        'Renewed',v_expires,p_renewal_date,p_document_url
 FROM public.member_ministries mm JOIN public.members m ON m.id=mm.member_id
 WHERE mm.id=ANY(v_ids);

 UPDATE public.member_ministries mm SET
  archived_documents=CASE WHEN mm.document_url IS NULL
   THEN COALESCE(mm.archived_documents,'[]'::jsonb)
   ELSE COALESCE(mm.archived_documents,'[]'::jsonb) ||
      jsonb_build_array(jsonb_build_object(
       'document_url',mm.document_url,'uploaded_at',mm.document_uploaded_at,
       'archived_at',v_now,'expiration_date',mm.expiration_date,
       'ministry',mm.ministry))
  END,
  status='Renewed',
  renewal_date=p_renewal_date,
  expiration_date=v_expires,
  document_url=p_document_url,
  document_uploaded_at=v_now,
  updated_at=v_now
 WHERE mm.id=ANY(v_ids);

 -- Keep legacy member summary consistent with remaining pending ministries;
 -- unselected assignments are untouched.
 WITH state AS (
   SELECT mm.member_id,
     count(*) FILTER (WHERE mm.status='Pending Verification') AS pending,
     count(*) FILTER (WHERE mm.status='Renewed' AND mm.expiration_date>=v_today) AS renewed,
     count(*) FILTER (WHERE mm.status='New' AND mm.expiration_date>=v_today) AS active_new,
     min(mm.expiration_date) FILTER (
       WHERE mm.status IN ('New','Renewed') AND mm.expiration_date>=v_today
     ) AS earliest
   FROM public.member_ministries mm
   WHERE mm.member_id IN (
     SELECT DISTINCT selected.member_id
     FROM public.member_ministries selected WHERE selected.id=ANY(v_ids)
   )
   GROUP BY mm.member_id
 )
 UPDATE public.members m
 SET status=CASE
    WHEN state.pending>0 THEN 'Pending Verification'
    WHEN state.renewed>0 THEN 'Renewed'
    WHEN state.active_new>0 THEN 'New'
    ELSE 'Inactive'
  END,
  expiration_date=CASE WHEN state.pending>0 THEN NULL ELSE state.earliest END,
  updated_at=v_now
 FROM state WHERE m.id=state.member_id;

 RETURN p_batch_id;
END;
$function$;

CREATE OR REPLACE FUNCTION public.registry_attach_ministry_letters_v2(p_assignment_ids uuid[], p_document_path text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
 v_actor uuid := auth.uid();
 v_ids uuid[];
 v_expected integer;
 v_locked integer;
 v_has_letter integer;
 v_parishes integer;
BEGIN
 IF v_actor IS NULL THEN RAISE EXCEPTION 'Administrator authorization required' USING ERRCODE='42501'; END IF;
 PERFORM 1 FROM registry_private.registration_administrators AS a WHERE a.user_id=v_actor AND a.active AND a.revoked_at IS NULL FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Administrator authorization required' USING ERRCODE='42501'; END IF;
 IF p_assignment_ids IS NULL OR cardinality(p_assignment_ids)=0 OR cardinality(p_assignment_ids)>100
    OR array_position(p_assignment_ids,NULL) IS NOT NULL THEN
   RAISE EXCEPTION 'Select 1 to 100 valid ministry assignments' USING ERRCODE='22023';
 END IF;
 SELECT array_agg(DISTINCT id ORDER BY id) INTO v_ids FROM unnest(p_assignment_ids) AS chosen(id);
 v_expected := cardinality(v_ids);
 IF v_expected <> cardinality(p_assignment_ids) THEN
   RAISE EXCEPTION 'Duplicate assignment IDs are not permitted' USING ERRCODE='22023';
 END IF;
 IF p_document_path IS NULL OR length(p_document_path)>200
    OR p_document_path !~ '^attachments/[a-f0-9-]{36}\.(pdf|png|jpg)$' THEN
   RAISE EXCEPTION 'Invalid immutable attachment path' USING ERRCODE='22023';
 END IF;
 IF NOT EXISTS(SELECT 1 FROM storage.objects WHERE bucket_id='member-documents' AND name=p_document_path) THEN
   RAISE EXCEPTION 'Private uploaded document is missing' USING ERRCODE='22023';
 END IF;
 -- Explicit row locks stop concurrent overwrites and serialize with verification.
 PERFORM 1 FROM public.members WHERE id IN
   (SELECT member_id FROM public.member_ministries WHERE id=ANY(v_ids))
   ORDER BY id FOR UPDATE;
 PERFORM 1 FROM public.member_ministries WHERE id=ANY(v_ids) ORDER BY id FOR UPDATE;
 GET DIAGNOSTICS v_locked = ROW_COUNT;
 IF v_locked <> v_expected THEN RAISE EXCEPTION 'One or more assignments do not exist' USING ERRCODE='22023'; END IF;
 SELECT count(*) INTO v_has_letter FROM public.member_ministries
   WHERE id=ANY(v_ids) AND document_url IS NOT NULL;
 IF v_has_letter>0 THEN RAISE EXCEPTION 'Existing letters cannot be overwritten by attachment' USING ERRCODE='22023'; END IF;
 -- Multi-member shared letters are restricted to one parish.
 SELECT count(DISTINCT lower(btrim(m.parish))) INTO v_parishes
   FROM public.member_ministries mm JOIN public.members m ON m.id=mm.member_id
   WHERE mm.id=ANY(v_ids);
 IF v_parishes<>1 THEN RAISE EXCEPTION 'Shared letters must cover one parish' USING ERRCODE='22023'; END IF;
 UPDATE public.member_ministries
    SET document_url=p_document_path,document_uploaded_at=transaction_timestamp()
    WHERE id=ANY(v_ids);
 -- Status, verification date, renewal date and expiration date are unchanged.
 RETURN jsonb_build_object('attached',true,'count',v_expected);
END;
$function$;

CREATE OR REPLACE FUNCTION public.registry_verify_ministries_v3(p_member_id uuid, p_membership_ids uuid[], p_status text, p_effective_date date, p_reason text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_actor uuid := auth.uid();
  v_today date := (transaction_timestamp() AT TIME ZONE 'Asia/Manila')::date;
  v_expires date;
  v_ids uuid[];
  v_expected integer;
  v_locked integer;
  v_invalid integer;
  v_pending integer;
  v_active_new integer;
  v_active_renewed integer;
  v_earliest date;
  v_member_status text;
BEGIN
  -- Avoid trusting frontend admin labels, user_metadata or JWT email.
  IF v_actor IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE = '42501';
  END IF;
  PERFORM 1 FROM registry_private.registration_administrators AS a
  WHERE a.user_id = v_actor AND a.active = true AND a.revoked_at IS NULL
  FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Administrator authorization required'
      USING ERRCODE = '42501';
  END IF;

  IF p_member_id IS NULL OR (p_status IS NULL OR p_status NOT IN ('New','Renewed'))
  THEN
    RAISE EXCEPTION 'Invalid member or verification decision'
      USING ERRCODE = '22023';
  END IF;
  -- Never equate upload time or data entry time with actual documented approval.
  -- No unearned future activation; require an independently entered explanation
  -- for retrospective effective dates. All checks remain server-authoritative.
  IF p_effective_date IS NULL OR p_effective_date > v_today
     OR p_effective_date < DATE '1900-01-01' THEN
    RAISE EXCEPTION 'Provide a valid documented effective date no later than today'
      USING ERRCODE = '22023';
  END IF;
  IF length(coalesce(btrim(p_reason), '')) > 500 OR (
     p_effective_date < v_today AND length(coalesce(btrim(p_reason), '')) < 12
  ) THEN
    RAISE EXCEPTION 'Historical effective dates require a reason of 12 to 500 characters'
      USING ERRCODE = '22023';
  END IF;
  IF p_membership_ids IS NULL OR cardinality(p_membership_ids) = 0
     OR array_position(p_membership_ids, NULL) IS NOT NULL
  THEN
    RAISE EXCEPTION 'Select at least one valid ministry assignment'
      USING ERRCODE = '22023';
  END IF;
  SELECT array_agg(DISTINCT id ORDER BY id)
    INTO v_ids
    FROM unnest(p_membership_ids) AS chosen(id);
  v_expected := cardinality(v_ids);
  IF v_expected <> cardinality(p_membership_ids) OR v_expected > 100 THEN
    RAISE EXCEPTION 'Duplicate or excessive ministry assignment IDs'
      USING ERRCODE = '22023';
  END IF;
  -- Serialize a member's verification/renewal activity at the parent row.
  PERFORM 1 FROM public.members WHERE id = p_member_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Member not found' USING ERRCODE = '22023';
  END IF;
  -- Lock only the selected assignments and reject any other member's IDs.
  PERFORM 1 FROM public.member_ministries AS mm
  WHERE mm.member_id = p_member_id AND mm.id = ANY(v_ids)
  ORDER BY mm.id FOR UPDATE;
  GET DIAGNOSTICS v_locked = ROW_COUNT;
  IF v_locked <> v_expected THEN
    RAISE EXCEPTION 'Assignments do not all belong to this member'
      USING ERRCODE = '22023';
  END IF;
  SELECT count(*) INTO v_invalid
  FROM public.member_ministries AS mm
  WHERE mm.id = ANY(v_ids)
    AND (
      (p_status = 'New' AND (
        mm.status <> 'Pending Verification'
        OR mm.renewal_date IS NOT NULL
        OR mm.expiration_date IS NOT NULL
      ))
      OR (p_status = 'Renewed' AND (
        mm.status NOT IN ('New','Renewed')
        OR (mm.renewal_date IS NOT NULL AND p_effective_date <= mm.renewal_date)
        OR (mm.start_date IS NOT NULL AND p_effective_date < mm.start_date)
      ))
      OR mm.document_url IS NULL
      OR NOT EXISTS (
        SELECT 1 FROM storage.objects AS o
        WHERE o.bucket_id = 'member-documents' AND o.name = mm.document_url
      )
    );
  IF v_invalid <> 0 THEN
    RAISE EXCEPTION 'Assignment is not eligible for this decision or lacks an existing private recommendation letter'
      USING ERRCODE = '22023';
  END IF;
  v_expires := (p_effective_date + INTERVAL '1 year')::date;

  -- This evidence records both the approval timestamp and the independent
  -- ministry effective date. No prior history is rewritten or backfilled.
  INSERT INTO public.audit_logs (member_id, admin_action, previous_state, new_state)
  SELECT p_member_id,
     CASE WHEN p_effective_date < v_today
       THEN 'MINISTRY_VERIFICATION_BACKDATED'
       ELSE 'MINISTRY_VERIFICATION_APPROVED'
     END,
     jsonb_build_object(
       'assignment_id', mm.id, 'ministry', mm.ministry,
       'status', mm.status, 'start_date', mm.start_date,
       'renewal_date', mm.renewal_date, 'expiration_date', mm.expiration_date,
       'document_path', mm.document_url),
     jsonb_build_object(
       'assignment_id', mm.id, 'ministry', mm.ministry,
       'status', p_status,
       'start_date', CASE WHEN p_status = 'New' THEN p_effective_date ELSE mm.start_date END,
       'renewal_date', CASE WHEN p_status = 'Renewed' THEN p_effective_date ELSE NULL END,
       'expiration_date', v_expires, 'document_path', mm.document_url,
       'effective_date', p_effective_date,
       'approved_at', transaction_timestamp(),
       'approved_by', v_actor,
       'reason', NULLIF(btrim(p_reason),''))
  FROM public.member_ministries AS mm
  WHERE mm.member_id = p_member_id AND mm.id = ANY(v_ids);

  UPDATE public.member_ministries AS mm
  SET status = p_status,
      start_date = CASE WHEN p_status = 'New' THEN p_effective_date ELSE mm.start_date END,
      renewal_date = CASE WHEN p_status = 'Renewed' THEN p_effective_date ELSE NULL END,
      expiration_date = v_expires,
      updated_at = transaction_timestamp()
  WHERE mm.member_id = p_member_id AND mm.id = ANY(v_ids);

  SELECT
    count(*) FILTER (WHERE status = 'Pending Verification'),
    count(*) FILTER (WHERE status = 'New'
                      AND expiration_date >= v_today),
    count(*) FILTER (WHERE status = 'Renewed'
                      AND expiration_date >= v_today),
    min(expiration_date) FILTER (WHERE status IN ('New','Renewed')
                                 AND expiration_date >= v_today)
  INTO v_pending, v_active_new, v_active_renewed, v_earliest
  FROM public.member_ministries WHERE member_id = p_member_id;

  v_member_status := CASE
    WHEN v_pending > 0 THEN 'Pending Verification'
    WHEN v_active_renewed > 0 THEN 'Renewed'
    WHEN v_active_new > 0 THEN 'New'
    ELSE 'Inactive'
  END;
  UPDATE public.members
  SET status = v_member_status,
      expiration_date = CASE WHEN v_pending > 0 THEN NULL ELSE v_earliest END,
      updated_at = transaction_timestamp()
  WHERE id = p_member_id;

  RETURN jsonb_build_object(
    'member_id', p_member_id,
    'updated_assignments', v_expected,
    'member_status', v_member_status,
    'effective_on', p_effective_date,
    'expires_on', v_expires
  );
END;
$function$;
REVOKE ALL ON FUNCTION public.allocate_certificate_issuance(text,uuid) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.allocate_certificate_issuance(text,uuid) TO service_role;
REVOKE ALL ON FUNCTION public.check_renewal_admin_access() FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.check_renewal_admin_access() TO service_role;
REVOKE ALL ON FUNCTION public.process_recommendation_renewal_batch(uuid,text,text,text,date,date,uuid[],text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.process_recommendation_renewal_batch(uuid,text,text,text,date,date,uuid[],text) TO authenticated, service_role;
REVOKE ALL ON FUNCTION public.registry_attach_ministry_letters_v2(uuid[],text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.registry_attach_ministry_letters_v2(uuid[],text) TO authenticated, service_role;
REVOKE ALL ON FUNCTION public.registry_verify_ministries_v3(uuid,uuid[],text,date,text) FROM PUBLIC, anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.registry_verify_ministries_v3(uuid,uuid[],text,date,text) TO authenticated, service_role;
