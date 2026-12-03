-- OP-01 ANNUAL VALIDITY TRANCHE / CANDIDATE / NOT AUTHORIZED TO APPLY.
-- Intentionally outside supabase/migrations. Execute only as one approved
-- transaction, after independent review, verified recovery and write freeze.
-- The supplied target digest/reference are anti-misdirection checks, NOT approval.
-- No fixture helpers, grant additions, business-row DML or feature activation.
BEGIN;
SET LOCAL lock_timeout='3s';
SET LOCAL statement_timeout='60s';
SET LOCAL search_path=pg_catalog,public;
DO $target$
DECLARE observed text;
BEGIN
 IF current_user <> 'postgres' OR current_setting('server_version_num')::int<>170006
 OR current_setting('transaction_isolation')<>'read committed'
 THEN RAISE EXCEPTION 'Annual migration: unexpected owner, PostgreSQL version or isolation'; END IF;
 SELECT encode(sha256(convert_to(system_identifier::text||':'||current_database(),'UTF8')),'hex')
 INTO observed FROM pg_catalog.pg_control_system();
 IF current_setting('lmr.release_target_fingerprint',true) IS DISTINCT FROM observed
 THEN RAISE EXCEPTION 'Annual migration: target identity mismatch'; END IF;
 IF length(btrim(coalesce(current_setting('lmr.release_review_reference',true),''))) NOT BETWEEN 12 AND 160
 THEN RAISE EXCEPTION 'Annual migration: missing review reference'; END IF;
END $target$;
-- Coordinated write freeze is mandatory; short lock timeout aborts rather than
-- queueing indefinitely. These locks stabilize the scoped data and ACL preflight.
LOCK TABLE public.members,public.member_ministries,public.certificate_downloads,
 public.recommendation_renewal_batches,public.recommendation_renewal_memberships,
 public.audit_logs,registry_private.registration_administrators,storage.objects
 IN SHARE ROW EXCLUSIVE MODE;
CREATE TEMP TABLE annual_candidate_expected(
 signature text PRIMARY KEY, definition_sha256 text NOT NULL,
 expected_roles text[] NOT NULL, definer boolean NOT NULL, replace_routine boolean NOT NULL
) ON COMMIT DROP;
INSERT INTO annual_candidate_expected VALUES
 ('public.allocate_certificate_issuance(text,uuid)','9856db336fcc8aa56946b1109bea356da10fc9d37b79971b18c07cf5b03cc7ca',ARRAY['postgres','service_role'],false,true),
 ('public.process_recommendation_renewal_batch(uuid,text,text,text,date,date,uuid[],text)','ab8c0d18b5d1e6037c7f77b7beadedf99ca92f6166bb0d0c94a90c73585f828f',ARRAY['authenticated','postgres','service_role'],true,true),
 ('registry_private.enforce_member_ministry_year_v1()','8eac77efcd084149f999b01c9419693a45a5506216e7b6739f5b66f92dcb5335',ARRAY['postgres'],false,true),
 ('public.check_renewal_admin_access()','a4bb390149846b157027ec4900a3c02d48aa736a1f1a90e31fefc5bf1b377bc4',ARRAY['postgres','service_role'],true,false);
DO $preflight$
DECLARE e record; p pg_proc%ROWTYPE; actual_roles text[];
BEGIN
 FOR e IN SELECT * FROM pg_temp.annual_candidate_expected LOOP
  SELECT * INTO p FROM pg_proc WHERE oid=to_regprocedure(e.signature);
  IF NOT FOUND THEN RAISE EXCEPTION 'Annual migration: missing prerequisite %',e.signature; END IF;
  IF encode(sha256(convert_to(replace(pg_get_functiondef(p.oid),chr(13)||chr(10),chr(10)),'UTF8')),'hex')<>e.definition_sha256
    OR pg_get_userbyid(p.proowner)<>'postgres' OR p.prosecdef<>e.definer
    OR p.proconfig IS DISTINCT FROM ARRAY['search_path=""']::text[]
  THEN RAISE EXCEPTION 'Annual migration: routine definition or owner drift: %',e.signature; END IF;
  SELECT array_agg(pg_get_userbyid(a.grantee)::text ORDER BY pg_get_userbyid(a.grantee)::text COLLATE "C") INTO actual_roles
  FROM aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a
  WHERE a.privilege_type='EXECUTE' AND a.grantee<>0 AND a.grantor=p.proowner AND NOT a.is_grantable;
  IF actual_roles IS DISTINCT FROM e.expected_roles OR EXISTS(
   SELECT 1 FROM aclexplode(coalesce(p.proacl,acldefault('f',p.proowner))) a
   WHERE a.grantee=0 OR a.grantor<>p.proowner OR a.is_grantable OR a.privilege_type<>'EXECUTE')
  THEN RAISE EXCEPTION 'Annual migration: routine ACL drift: %',e.signature; END IF;
  IF has_function_privilege('anon',p.oid,'EXECUTE')
   OR has_function_privilege('authenticated',p.oid,'EXECUTE')<>('authenticated'=ANY(e.expected_roles))
   OR has_function_privilege('service_role',p.oid,'EXECUTE')<>('service_role'=ANY(e.expected_roles))
  THEN RAISE EXCEPTION 'Annual migration: effective routine rights drift: %',e.signature; END IF;
 END LOOP;
 IF NOT EXISTS(SELECT 1 FROM pg_trigger WHERE tgrelid='public.member_ministries'::regclass
  AND tgname='trg_pr55_ministry_one_year' AND tgenabled='O' AND tgtype=23
  AND tgfoid='registry_private.enforce_member_ministry_year_v1()'::regprocedure)
 THEN RAISE EXCEPTION 'Annual migration: annual trigger missing or altered'; END IF;
END $preflight$;
CREATE TEMP TABLE annual_candidate_before ON COMMIT DROP AS
 SELECT e.signature,p.oid,p.proowner,p.proacl,p.prosecdef,p.proconfig,pg_get_functiondef(p.oid) AS definition
 FROM pg_temp.annual_candidate_expected e JOIN pg_proc p ON p.oid=to_regprocedure(e.signature);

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
     OR v_expiration_date IS NULL
     OR v_expiration_date < (transaction_timestamp() AT TIME ZONE 'Asia/Manila')::date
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
 IF p_renewal_date < DATE '1900-01-01' OR p_renewal_date > v_today THEN
  RAISE EXCEPTION 'Future-dated renewal is not permitted' USING ERRCODE='22023';
 END IF;

 -- Require the existing private object for this exact batch. Upload is not approval.
 IF p_document_url !~ ('^batch-renewals/' || p_batch_id::text || '/recommendation-letter\.(pdf|png|jpg|jpeg|webp)$')
    OR NOT EXISTS (SELECT 1 FROM storage.objects WHERE bucket_id = 'member-documents' AND name = p_document_url)
 THEN RAISE EXCEPTION 'Private renewal letter must exist at the exact batch path' USING ERRCODE='22023';
 END IF;

 v_expires := (p_renewal_date + interval '1 year')::date;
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
   AND mm.status IN ('New','Renewed')
   AND mm.expiration_date IS NOT NULL
   AND (mm.start_date IS NULL OR p_renewal_date >= mm.start_date)
   AND (mm.renewal_date IS NULL OR p_renewal_date > mm.renewal_date);
 IF v_in_scope<>v_expected THEN
  RAISE EXCEPTION 'Assignment outside scope, missing validity, or stale renewal date; review required'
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

CREATE OR REPLACE FUNCTION registry_private.enforce_member_ministry_year_v1()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE
  v_check boolean;
  v_anchor date;
BEGIN
  -- Preserve pre-existing exceptions on unrelated metadata updates; validate
  -- every new row and every actual status/date transition.
  IF TG_OP = 'INSERT' THEN
    v_check := true;
  ELSE
    v_check := NEW.status IS DISTINCT FROM OLD.status
      OR NEW.start_date IS DISTINCT FROM OLD.start_date
      OR NEW.renewal_date IS DISTINCT FROM OLD.renewal_date
      OR NEW.expiration_date IS DISTINCT FROM OLD.expiration_date;
  END IF;

  IF NOT v_check OR NEW.status NOT IN ('New','Renewed') THEN
    RETURN NEW;
  END IF;

  v_anchor := CASE
    WHEN NEW.status = 'New' THEN NEW.start_date
    ELSE NEW.renewal_date
  END;

  IF v_anchor IS NULL
    OR v_anchor < DATE '1900-01-01'
    OR v_anchor > (transaction_timestamp() AT TIME ZONE 'Asia/Manila')::date
    OR NEW.expiration_date IS NULL
    OR NEW.expiration_date IS DISTINCT FROM (v_anchor + INTERVAL '1 year')::date
  THEN
    RAISE EXCEPTION
      'Active ministry registration must expire one calendar year after verification or renewal'
      USING ERRCODE = '23514';
  END IF;

  RETURN NEW;
END
$function$
;

-- CREATE OR REPLACE preserves existing routine identities and grants. Do not
-- replay the review fixture's REVOKE/GRANT clauses or introduce new privileges.
DO $postflight$
DECLARE e record; p pg_proc%ROWTYPE;
BEGIN
 FOR e IN SELECT x.*,b.oid,b.proowner,b.proacl,b.prosecdef,b.proconfig,b.definition
          FROM pg_temp.annual_candidate_expected x JOIN pg_temp.annual_candidate_before b USING(signature) LOOP
  SELECT * INTO p FROM pg_proc WHERE oid=to_regprocedure(e.signature);
  IF NOT FOUND OR p.oid<>e.oid OR p.proowner<>e.proowner OR p.proacl IS DISTINCT FROM e.proacl
    OR p.prosecdef<>e.prosecdef OR p.proconfig IS DISTINCT FROM e.proconfig
    OR (pg_get_functiondef(p.oid) IS DISTINCT FROM e.definition)<>e.replace_routine
  THEN RAISE EXCEPTION 'Annual migration: routine identity, ACL or replacement postflight failed: %',e.signature; END IF;
 END LOOP;
END $postflight$;
NOTIFY pgrst, 'reload schema';
COMMIT;
