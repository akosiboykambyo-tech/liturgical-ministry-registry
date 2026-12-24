-- REVIEW ONLY / SLICE 3A first hardening tranche. NOT A MIGRATION.
-- Existing TEST and Production forbidden. Requires synthetic Slice 1+2 fixture.
BEGIN;
DO $$ BEGIN
 IF current_database()<>'lmr_v2_disposable' OR to_regclass('registry_private.v2_disposable_fixture') IS NULL
 THEN RAISE EXCEPTION 'Disposable fixture required'; END IF;
 IF NOT EXISTS(SELECT 1 FROM registry_private.v2_disposable_fixture WHERE marker='synthetic-rc1-v2')
 OR to_regprocedure('public.registry_submit_identity_change_v2(uuid,uuid,jsonb,jsonb)') IS NULL
 THEN RAISE EXCEPTION 'Slice 2 fixture required'; END IF;
END $$;

-- Explicit fixture ACLs, including column-level grants. This does not establish
-- the deployed effective ACL, inherited roles, RPC inventory or service jobs.
DO $acl$
DECLARE t text; cols text; role_name text; priv text;
BEGIN
 FOREACH t IN ARRAY ARRAY['members','member_ministries','duplicate_flags','import_batches','audit_logs'] LOOP
  EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY',t);
  SELECT string_agg(quote_ident(a.attname),',' ORDER BY a.attnum) INTO cols FROM pg_attribute a
  WHERE a.attrelid=format('public.%I',t)::regclass AND a.attnum>0 AND NOT a.attisdropped;
  FOREACH role_name IN ARRAY ARRAY['PUBLIC','anon','authenticated','service_role'] LOOP
   IF role_name='service_role' AND NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname=role_name) THEN CONTINUE; END IF;
   EXECUTE format('REVOKE INSERT,UPDATE,DELETE,TRUNCATE,TRIGGER,REFERENCES ON TABLE public.%I FROM %s',t,CASE WHEN role_name='PUBLIC' THEN 'PUBLIC' ELSE quote_ident(role_name) END);
   FOREACH priv IN ARRAY ARRAY['INSERT','UPDATE','REFERENCES'] LOOP
    EXECUTE format('REVOKE %s (%s) ON TABLE public.%I FROM %s',priv,cols,t,CASE WHEN role_name='PUBLIC' THEN 'PUBLIC' ELSE quote_ident(role_name) END);
   END LOOP;
  END LOOP;
 END LOOP;
END $acl$;
-- Additional preservation fence even for definer paths; explicit privileged
-- recovery/retention process must be designed separately, not a session bypass.
CREATE FUNCTION registry_private.v2_forbid_destructive() RETURNS trigger
LANGUAGE plpgsql SET search_path='' AS $$
BEGIN RAISE EXCEPTION 'Protected registry history cannot be destroyed by this path' USING ERRCODE='42501'; END $$;
CREATE TRIGGER v2_protect_member_delete BEFORE DELETE ON public.members FOR EACH ROW EXECUTE FUNCTION registry_private.v2_forbid_destructive();
CREATE TRIGGER v2_protect_flags_delete BEFORE DELETE ON public.duplicate_flags FOR EACH ROW EXECUTE FUNCTION registry_private.v2_forbid_destructive();
CREATE TRIGGER v2_protect_import_delete BEFORE DELETE ON public.import_batches FOR EACH ROW EXECUTE FUNCTION registry_private.v2_forbid_destructive();
CREATE TRIGGER v2_protect_audit_change BEFORE UPDATE OR DELETE ON public.audit_logs FOR EACH ROW EXECUTE FUNCTION registry_private.v2_forbid_destructive();
DO $$ DECLARE t regclass; BEGIN
 FOREACH t IN ARRAY ARRAY['public.members'::regclass,'public.member_ministries'::regclass,'public.duplicate_flags'::regclass,
 'public.import_batches'::regclass,'public.audit_logs'::regclass,'registry_private.identity_review_events'::regclass] LOOP
  EXECUTE format('CREATE TRIGGER v2_protect_truncate BEFORE TRUNCATE ON %s FOR EACH STATEMENT EXECUTE FUNCTION registry_private.v2_forbid_destructive()',t);
 END LOOP;
END $$;

-- Revision increments only on authorized identity change; no client supplied revision.
ALTER TABLE public.members ADD COLUMN identity_revision bigint NOT NULL DEFAULT 1 CHECK(identity_revision>0);
-- All pre-hardening correction snapshots remain historical and cannot approve
-- a changed subject without a fresh submission. No backdating of evidence.
CREATE OR REPLACE FUNCTION registry_private.v2_subject(p_member uuid,p_lock boolean) RETURNS jsonb
LANGUAGE plpgsql VOLATILE SET search_path='' AS $$
DECLARE m public.members%ROWTYPE;
BEGIN
 IF p_lock THEN SELECT * INTO m FROM public.members WHERE id=p_member FOR UPDATE;
 ELSE SELECT * INTO m FROM public.members WHERE id=p_member; END IF;
 IF NOT FOUND THEN RETURN NULL; END IF;
 RETURN jsonb_build_object('member_id',m.id,'uid',m.uid,'first_name',m.first_name,'last_name',m.last_name,'parish',m.parish,'identity_revision',m.identity_revision);
END $$;
CREATE OR REPLACE FUNCTION registry_private.v2_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path='' AS $$
DECLARE p registry_private.identity_write_permits%ROWTYPE;
BEGIN
 IF TG_OP='UPDATE' THEN
   IF NEW.identity_revision IS DISTINCT FROM OLD.identity_revision THEN RAISE EXCEPTION 'Identity revision is server controlled' USING ERRCODE='42501'; END IF;
   IF NEW.id IS DISTINCT FROM OLD.id OR NEW.uid IS DISTINCT FROM OLD.uid OR NEW.service_year IS DISTINCT FROM OLD.service_year THEN
     RAISE EXCEPTION 'Registry identity identifiers are immutable' USING ERRCODE='42501'; END IF;
   IF ROW(NEW.first_name,NEW.last_name,NEW.parish) IS NOT DISTINCT FROM ROW(OLD.first_name,OLD.last_name,OLD.parish)
   THEN RETURN NEW; END IF;
   IF NEW.parish IS DISTINCT FROM OLD.parish THEN RAISE EXCEPTION 'Transfer requires separate supervised workflow' USING ERRCODE='42501'; END IF;
   DELETE FROM registry_private.identity_write_permits
   WHERE member_id=NEW.id AND actor_id=auth.uid() AND transaction_id=pg_current_xact_id()
   AND operation='identity_update'
   AND identity_payload=jsonb_build_object('first_name',NEW.first_name,'last_name',NEW.last_name,'parish',NEW.parish)
   RETURNING * INTO p;
   IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM registry_private.identity_review_cases c
      WHERE c.id=p.case_id AND c.target_member_id=NEW.id AND c.operation='identity_update'
       AND c.status='pending' AND c.version=p.case_version AND c.submitted_by<>p.actor_id
       AND c.incoming_payload=p.identity_payload AND registry_private.v2_digest(c.candidate_snapshot)=p.candidate_digest
       AND c.subject_snapshot=jsonb_build_object('member_id',OLD.id,'uid',OLD.uid,'first_name',OLD.first_name,'last_name',OLD.last_name,'parish',OLD.parish,'identity_revision',OLD.identity_revision))
   THEN RAISE EXCEPTION 'Correction requires current independent v2 approval' USING ERRCODE='42501'; END IF;
   NEW.identity_revision:=OLD.identity_revision+1;
   RETURN NEW;
 END IF;
 IF NEW.identity_revision<>1 THEN RAISE EXCEPTION 'Invalid initial revision' USING ERRCODE='42501'; END IF;
 DELETE FROM registry_private.identity_write_permits
 WHERE member_id=NEW.id AND actor_id=auth.uid() AND transaction_id=pg_current_xact_id()
 AND operation='create' AND identity_payload=jsonb_build_object('first_name',NEW.first_name,'last_name',NEW.last_name,
 'parish',NEW.parish,'service_year',NEW.service_year,'ministries',to_jsonb(NEW.ministries),'notes',NEW.notes)
 RETURNING * INTO p;
 IF NOT FOUND THEN RAISE EXCEPTION 'Registration requires v2 authorization' USING ERRCODE='42501'; END IF;
 IF p.case_id IS NOT NULL AND NOT EXISTS(SELECT 1 FROM registry_private.identity_review_cases c
 WHERE c.id=p.case_id AND c.version=p.case_version AND c.status='pending'
 AND registry_private.v2_digest(c.candidate_snapshot)=p.candidate_digest
 AND c.incoming_payload=p.identity_payload AND c.submitted_by<>p.actor_id)
 THEN RAISE EXCEPTION 'Invalid review authorization' USING ERRCODE='42501'; END IF;
 RETURN NEW;
END $$;
CREATE OR REPLACE FUNCTION registry_private.v2_candidates(p jsonb) RETURNS jsonb
LANGUAGE sql VOLATILE SET search_path='' AS $$
 SELECT coalesce(jsonb_agg(jsonb_build_object('member_id',m.id,'uid',m.uid,
 'first_name',m.first_name,'last_name',m.last_name,'parish',m.parish,'identity_revision',m.identity_revision,
 'match_kind',CASE WHEN registry_private.v2_name_normalize(m.first_name)=registry_private.v2_name_normalize(p->>'first_name')
 AND registry_private.v2_name_normalize(m.last_name)=registry_private.v2_name_normalize(p->>'last_name')
 THEN CASE WHEN registry_private.v2_name_normalize(m.parish)=registry_private.v2_name_normalize(p->>'parish')
 THEN 'exact' ELSE 'cross_parish' END ELSE 'similar' END) ORDER BY m.id),'[]'::jsonb)
 FROM public.members m
 WHERE registry_private.v2_names_similar(m.first_name,p->>'first_name')
 AND registry_private.v2_names_similar(m.last_name,p->>'last_name')
$$;

CREATE OR REPLACE FUNCTION public.registry_submit_identity_change_v2(p_request_id uuid,p_member_id uuid,p_data jsonb,p_expected_subject jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path='' AS $$
DECLARE a uuid; old jsonb; p jsonb; s jsonb; related uuid[]; d text; o jsonb; c uuid; st text;
BEGIN
 a:=registry_private.v2_actor(); PERFORM registry_private.v2_lock();
 IF p_member_id IS NULL OR p_data IS NULL OR jsonb_typeof(p_data)<>'object'
 OR p_expected_subject IS NULL OR jsonb_typeof(p_expected_subject)<>'object'
 OR EXISTS(SELECT 1 FROM jsonb_object_keys(p_data) k(key) WHERE key NOT IN ('first_name','last_name','parish'))
 OR jsonb_typeof(p_data->'first_name') IS DISTINCT FROM 'string'
 OR jsonb_typeof(p_data->'last_name') IS DISTINCT FROM 'string'
 OR jsonb_typeof(p_data->'parish') IS DISTINCT FROM 'string'
 THEN RAISE EXCEPTION 'Invalid correction fields' USING ERRCODE='22023'; END IF;
 p:=jsonb_build_object('first_name',btrim(p_data->>'first_name'),'last_name',btrim(p_data->>'last_name'),'parish',btrim(p_data->>'parish'));
 IF registry_private.v2_name_normalize(p->>'first_name')='' OR registry_private.v2_name_normalize(p->>'last_name')=''
 OR registry_private.v2_name_normalize(p->>'parish')='' OR length(p->>'first_name')>100 OR length(p->>'last_name')>100 OR length(p->>'parish')>200
 THEN RAISE EXCEPTION 'Invalid correction values' USING ERRCODE='22023'; END IF;
 d:=registry_private.v2_digest(jsonb_build_object('op','identity_update','member_id',p_member_id,'payload',p,'expected',p_expected_subject));
 o:=registry_private.v2_replay(a,p_request_id,d); IF o IS NOT NULL THEN RETURN o; END IF;
 old:=registry_private.v2_subject(p_member_id,true);
 IF old IS NULL OR old IS DISTINCT FROM p_expected_subject THEN
  RETURN registry_private.v2_record(a,p_request_id,d,jsonb_build_object('status','stale_subject','member_id',p_member_id));
 END IF;
 IF p=old-'member_id'-'uid'-'identity_revision' THEN
  RETURN registry_private.v2_record(a,p_request_id,d,jsonb_build_object('status','unchanged','member_id',p_member_id));
 END IF;
 st:=CASE WHEN p->>'parish' IS DISTINCT FROM old->>'parish' THEN 'referred' ELSE 'pending' END;
 s:=registry_private.v2_case_candidates(p,p_member_id); related:=registry_private.v2_case_related(p,NULL,p_member_id);
 INSERT INTO registry_private.identity_review_cases(operation,source,target_member_id,subject_snapshot,submitted_by,status,incoming_payload,payload_digest,candidate_snapshot,related_case_ids)
 VALUES('identity_update','identity_edit',p_member_id,old,a,st,p,registry_private.v2_digest(p),s,related) RETURNING id INTO c;
 PERFORM registry_private.v2_snapshot(c,1,s);
 PERFORM registry_private.v2_event(c,1,a,'submitted',NULL,NULL);
 IF st='referred' THEN PERFORM registry_private.v2_event(c,1,a,'refer_transfer','Parish change referred without member mutation',NULL); END IF;
 RETURN registry_private.v2_record(a,p_request_id,d,jsonb_build_object('status',CASE WHEN st='referred' THEN 'referred' ELSE 'review_required' END,'case_id',c,'version',1));
END $$;
CREATE FUNCTION registry_private.v2_can_review(a uuid) RETURNS boolean
LANGUAGE sql VOLATILE SET search_path='' AS $$
 SELECT EXISTS(SELECT 1 FROM registry_private.identity_reviewer_grants g WHERE g.user_id=a AND g.active AND g.revoked_at IS NULL)
$$;

-- Case-version bound evidence records are private and append-only.
-- This tranche accepts ONLY verified existing ministry assignment references.
-- A row fingerprint is NOT proof of document contents or of a distinct incoming
-- person's identity; distinct-person creation stays blocked until a trusted
-- incoming evidence reference source is approved and implemented.
CREATE TABLE registry_private.v2_review_evidence (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 case_id uuid NOT NULL REFERENCES registry_private.identity_review_cases(id) ON DELETE RESTRICT,
 case_version integer NOT NULL CHECK(case_version>0),
 actor_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
 request_id uuid NOT NULL,
 decision text NOT NULL CHECK(decision IN ('same_person','different_person','approve_identity_change','discard')),
 evidence jsonb NOT NULL CHECK(jsonb_typeof(evidence)='array' AND jsonb_array_length(evidence)>0),
 recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 UNIQUE(actor_id,request_id),
 UNIQUE(case_id,case_version)
);
ALTER TABLE registry_private.v2_review_evidence ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON registry_private.v2_review_evidence FROM PUBLIC,anon,authenticated;
CREATE TRIGGER v2_review_evidence_immutable BEFORE UPDATE OR DELETE ON registry_private.v2_review_evidence FOR EACH ROW EXECUTE FUNCTION registry_private.v2_forbid_destructive();
CREATE TRIGGER v2_review_evidence_no_truncate BEFORE TRUNCATE ON registry_private.v2_review_evidence FOR EACH STATEMENT EXECUTE FUNCTION registry_private.v2_forbid_destructive();

-- Only current matching subject/candidates are eligible. The source is read
-- from the database, not arbitrary free-text or a supplied URL/digest alone.
CREATE FUNCTION registry_private.v2_evidence_options(c registry_private.identity_review_cases,s jsonb,p_lock boolean DEFAULT false) RETURNS jsonb
LANGUAGE plpgsql VOLATILE SET search_path='' AS $$
DECLARE ids uuid[]; outj jsonb;
BEGIN
 SELECT coalesce(array_agg((x->>'member_id')::uuid ORDER BY x->>'member_id'),'{}'::uuid[])
 INTO ids FROM jsonb_array_elements(s) e(x);
 IF c.target_member_id IS NOT NULL THEN ids:=array_append(ids,c.target_member_id); END IF;
 -- Lock member rows before assignment rows in deterministic ID order. Existing
 -- maintenance paths must still be checked for complete lock-order parity.
 IF p_lock THEN
  PERFORM 1 FROM public.members WHERE id=ANY(ids) ORDER BY id FOR UPDATE;
  PERFORM 1 FROM public.member_ministries WHERE member_id=ANY(ids) ORDER BY member_id,id FOR SHARE;
 END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('member_id',m.id,'assignment_id',mm.id,
 'source','verified_ministry_record','fingerprint',registry_private.v2_digest(jsonb_build_object(
 'subject',registry_private.v2_subject(m.id,false),'assignment',to_jsonb(mm))))
 ORDER BY m.id,mm.id),'[]'::jsonb) INTO outj
 FROM public.members m JOIN public.member_ministries mm ON mm.member_id=m.id
 WHERE m.id=ANY(ids) AND mm.status IN ('New','Renewed') AND nullif(btrim(mm.document_url),'') IS NOT NULL
 AND mm.expiration_date IS NOT NULL AND (CASE WHEN mm.status='New' THEN mm.start_date ELSE mm.renewal_date END) IS NOT NULL;
 RETURN outj;
END $$;

CREATE FUNCTION public.registry_get_review_evidence_options_v2(p_case_id uuid,p_expected_version integer) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path='' AS $$
DECLARE a uuid; c registry_private.identity_review_cases%ROWTYPE;
BEGIN
 a:=registry_private.v2_actor(true);
 SELECT * INTO c FROM registry_private.identity_review_cases WHERE id=p_case_id;
 IF NOT FOUND OR c.submitted_by=a THEN RAISE EXCEPTION 'Independent reviewer required' USING ERRCODE='42501'; END IF;
 IF c.status NOT IN ('pending','referred') OR c.version IS DISTINCT FROM p_expected_version THEN
  RETURN jsonb_build_object('status','stale','version',c.version); END IF;
 RETURN jsonb_build_object('status','found','case_id',c.id,'version',c.version,
 'legacy_provenance',CASE WHEN c.source='legacy' THEN 'original_submitter_unknown' ELSE 'recorded_submitter' END,
 'options',registry_private.v2_evidence_options(c,c.candidate_snapshot));
END $$;

-- Evidence must cover each detected candidate AND correction subject exactly
-- once. Reviewers explicitly attest disposition based on existing record.
-- Fingerprints rechecked under row locks. No documents/IDs collected anew.
CREATE FUNCTION registry_private.v2_check_review_evidence(c registry_private.identity_review_cases,a uuid,d text,target uuid,e jsonb,s jsonb) RETURNS jsonb
LANGUAGE plpgsql VOLATILE SET search_path='' AS $$
DECLARE opts jsonb; item jsonb; expected uuid[]; seen uuid[]:='{}'; mid uuid; required text; clean jsonb:='[]';
BEGIN
 IF d='different_person' THEN
  RAISE EXCEPTION 'Distinct incoming identity requires approved existing evidence source; hold for supervised review' USING ERRCODE='42501';
 END IF;
 IF e IS NULL OR jsonb_typeof(e) IS DISTINCT FROM 'array' THEN RAISE EXCEPTION 'Structured review evidence required' USING ERRCODE='22023'; END IF;
 SELECT coalesce(array_agg((x->>'member_id')::uuid ORDER BY x->>'member_id'),'{}'::uuid[]) INTO expected FROM jsonb_array_elements(s) z(x);
 IF c.target_member_id IS NOT NULL THEN expected:=array_append(expected,c.target_member_id); END IF;
 IF cardinality(expected)=0 OR jsonb_array_length(e)<>cardinality(expected) OR cardinality(expected)>100
 THEN RAISE EXCEPTION 'Evidence must cover every current candidate and correction subject; otherwise hold' USING ERRCODE='22023'; END IF;
 opts:=registry_private.v2_evidence_options(c,s,true);
 FOR item IN SELECT value FROM jsonb_array_elements(e) LOOP
  IF jsonb_typeof(item) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'Invalid evidence item' USING ERRCODE='22023'; END IF;
  IF EXISTS(SELECT 1 FROM jsonb_object_keys(item) k(key) WHERE key NOT IN ('member_id','assignment_id','fingerprint','disposition'))
  OR jsonb_typeof(item->'member_id') IS DISTINCT FROM 'string'
  OR jsonb_typeof(item->'assignment_id') IS DISTINCT FROM 'string'
  OR jsonb_typeof(item->'fingerprint') IS DISTINCT FROM 'string'
  OR jsonb_typeof(item->'disposition') IS DISTINCT FROM 'string'
  OR coalesce(item->>'member_id','') !~ '^[0-9a-fA-F-]{36}$'
  THEN RAISE EXCEPTION 'Invalid evidence fields' USING ERRCODE='22023'; END IF;
  mid:=(item->>'member_id')::uuid;
  IF NOT(mid=ANY(expected)) OR mid=ANY(seen) THEN RAISE EXCEPTION 'Unrelated or duplicate evidence' USING ERRCODE='22023'; END IF;
  required:=CASE WHEN d='discard' THEN 'discard_incoming'
   WHEN d='approve_identity_change' AND mid=c.target_member_id THEN 'correct_subject'
   WHEN d='same_person' AND mid=target THEN 'same_person'
   ELSE 'distinct_candidate' END;
  IF item->>'disposition' IS DISTINCT FROM required THEN RAISE EXCEPTION 'Explicit candidate disposition required' USING ERRCODE='22023'; END IF;
  IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(opts) z(x) WHERE x->>'member_id'=mid::text
   AND x->>'assignment_id'=item->>'assignment_id' AND x->>'fingerprint'=item->>'fingerprint')
  THEN RAISE EXCEPTION 'Evidence unavailable, unrelated or changed' USING ERRCODE='22023'; END IF;
  seen:=array_append(seen,mid);
  clean:=clean||jsonb_build_array(item||jsonb_build_object('source','verified_ministry_record'));
 END LOOP;
 RETURN clean;
END $$;

CREATE OR REPLACE FUNCTION public.registry_get_identity_review_v2(p_case_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path='' AS $$
DECLARE c registry_private.identity_review_cases%ROWTYPE; a uuid; reviewer boolean;
BEGIN
 a:=registry_private.v2_actor(); reviewer:=registry_private.v2_can_review(a);
 SELECT * INTO c FROM registry_private.identity_review_cases WHERE id=p_case_id;
 IF NOT FOUND OR (c.submitted_by<>a AND NOT reviewer) THEN RETURN jsonb_build_object('status','not_found'); END IF;
 IF NOT reviewer OR c.submitted_by=a THEN RETURN jsonb_build_object('case_id',c.id,'status',c.status,'version',c.version,'operation',c.operation,'source',c.source,'incoming',c.incoming_payload,'match_count',jsonb_array_length(c.candidate_snapshot),'result_member_id',c.result_member_id); END IF;
 RETURN jsonb_build_object('case_id',c.id,'status',c.status,'version',c.version,'submitted_by',c.submitted_by,
 'submitted_at',c.submitted_at,'operation',c.operation,'source',c.source,'target_member_id',c.target_member_id,'subject',c.subject_snapshot,'legacy_flag_id',c.legacy_flag_id,'incoming',c.incoming_payload-'notes','candidates',c.candidate_snapshot,
 'related_case_ids',to_jsonb(c.related_case_ids),'result_member_id',c.result_member_id);
END $$;
CREATE OR REPLACE FUNCTION public.registry_list_identity_reviews_v2(p_limit integer DEFAULT 50,p_after uuid DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path='' AS $$
DECLARE o jsonb; a uuid; reviewer boolean;
BEGIN
 a:=registry_private.v2_actor(); reviewer:=registry_private.v2_can_review(a);
 IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'Invalid page size' USING ERRCODE='22023'; END IF;
 SELECT coalesce(jsonb_agg(to_jsonb(q) ORDER BY q.case_id),'[]'::jsonb) INTO o
 FROM (SELECT id AS case_id,status,version,submitted_at FROM registry_private.identity_review_cases
 WHERE (reviewer OR submitted_by=a) AND status IN ('pending','referred') AND (p_after IS NULL OR id>p_after) ORDER BY id LIMIT p_limit) q;
 RETURN o;
END $$;
CREATE OR REPLACE FUNCTION public.registry_list_legacy_duplicate_flags_v2(p_after uuid DEFAULT NULL,p_limit integer DEFAULT 50) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path='' AS $$
DECLARE rows jsonb;
BEGIN
 PERFORM registry_private.v2_actor(true);
 IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'Invalid page size' USING ERRCODE='22023'; END IF;
 SELECT coalesce(jsonb_agg(to_jsonb(q) ORDER BY q.flag_id),'[]'::jsonb) INTO rows
 FROM (SELECT f.id AS flag_id,f.existing_member_id,f.created_at,c.id AS case_id,
 CASE WHEN c.id IS NOT NULL THEN c.status ELSE 'unadopted' END AS status
 FROM public.duplicate_flags f LEFT JOIN registry_private.identity_review_cases c ON c.legacy_flag_id=f.id
 WHERE f.resolved IS NOT TRUE AND (p_after IS NULL OR f.id>p_after) ORDER BY f.id LIMIT p_limit) q;
 RETURN rows;
END $$;
CREATE OR REPLACE FUNCTION public.registry_resolve_identity_review_with_evidence_v2(p_request_id uuid,p_case_id uuid,p_expected_version integer,
 p_decision text,p_target_candidate_id uuid,p_reason text,p_evidence jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path='' AS $$
DECLARE a uuid; c registry_private.identity_review_cases%ROWTYPE; s jsonb; related uuid[]; d text;
 o jsonb; r text; mid uuid; target public.members%ROWTYPE; next_status text; subject_now jsonb; legacy_row public.duplicate_flags%ROWTYPE; evidence_checked jsonb; terminal boolean;
BEGIN
 a:=registry_private.v2_actor(true); PERFORM registry_private.v2_lock();
 r:=btrim(p_reason);
 IF p_case_id IS NULL OR p_expected_version IS NULL OR p_expected_version<1 OR
 p_decision IS NULL OR p_decision NOT IN ('same_person','different_person','discard','hold','refer_transfer','approve_identity_change')
 OR r IS NULL OR length(r) NOT BETWEEN 12 AND 500
 OR ((p_decision='same_person') IS DISTINCT FROM (p_target_candidate_id IS NOT NULL))
 THEN RAISE EXCEPTION 'Invalid review decision' USING ERRCODE='22023'; END IF;
 d:=registry_private.v2_digest(jsonb_build_object('op','resolve','case',p_case_id,'version',p_expected_version,
 'decision',p_decision,'target',p_target_candidate_id,'reason',r,'evidence',p_evidence));
 o:=registry_private.v2_replay(a,p_request_id,d); IF o IS NOT NULL THEN RETURN o; END IF;
 SELECT * INTO c FROM registry_private.identity_review_cases WHERE id=p_case_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Review case unavailable' USING ERRCODE='22023'; END IF;
 IF c.submitted_by=a THEN RAISE EXCEPTION 'Independent reviewer required' USING ERRCODE='42501'; END IF;
 IF c.status NOT IN ('pending','referred') THEN RAISE EXCEPTION 'Case already closed' USING ERRCODE='22023'; END IF;
 terminal:=p_decision IN ('same_person','different_person','approve_identity_change','discard');
 IF terminal AND c.source='legacy' THEN RAISE EXCEPTION 'Historical submitter unknown; supervised legacy review required' USING ERRCODE='42501'; END IF;
 IF c.version<>p_expected_version THEN
  RETURN registry_private.v2_record(a,p_request_id,d,jsonb_build_object('status','stale','case_id',c.id,'version',c.version));
 END IF;
 IF c.operation='identity_update' THEN
  subject_now:=registry_private.v2_subject(c.target_member_id,true);
  IF subject_now IS DISTINCT FROM c.subject_snapshot AND p_decision NOT IN ('discard','hold') THEN
   RETURN registry_private.v2_record(a,p_request_id,d,jsonb_build_object('status','stale_subject','case_id',c.id,'version',c.version));
  END IF;
 END IF;
 IF c.source='legacy' THEN
  SELECT * INTO legacy_row FROM public.duplicate_flags WHERE id=c.legacy_flag_id FOR UPDATE;
  IF NOT FOUND OR legacy_row.resolved IS TRUE OR registry_private.v2_digest(to_jsonb(legacy_row))<>c.legacy_digest
   THEN RAISE EXCEPTION 'Legacy evidence changed; reconciliation stopped' USING ERRCODE='22023'; END IF;
 END IF;
 s:=registry_private.v2_case_candidates(c.incoming_payload,c.target_member_id);
 related:=registry_private.v2_case_related(c.incoming_payload,c.id,c.target_member_id);
 IF s IS DISTINCT FROM c.candidate_snapshot OR related IS DISTINCT FROM c.related_case_ids
 OR c.policy_version<>'names-nfc-levenshtein-v1' THEN
  UPDATE registry_private.identity_review_cases SET version=version+1,candidate_snapshot=s,related_case_ids=related,
    policy_version='names-nfc-levenshtein-v1' WHERE id=c.id RETURNING * INTO c;
  PERFORM registry_private.v2_snapshot(c.id,c.version,s);
  PERFORM registry_private.v2_event(c.id,c.version,a,'refreshed',NULL,NULL);
  RETURN registry_private.v2_record(a,p_request_id,d,jsonb_build_object('status','stale','case_id',c.id,'version',c.version));
 END IF;
 IF c.status='referred' AND p_decision NOT IN ('hold','discard','refer_transfer') THEN
  RAISE EXCEPTION 'Transfer requires separate supervised workflow' USING ERRCODE='42501'; END IF;
 IF (c.operation='identity_update' AND p_decision IN ('same_person','different_person')) OR
 (c.operation='create' AND p_decision='approve_identity_change') THEN
  RAISE EXCEPTION 'Decision incompatible with case operation' USING ERRCODE='22023'; END IF;
 IF terminal THEN
  evidence_checked:=registry_private.v2_check_review_evidence(c,a,p_decision,p_target_candidate_id,p_evidence,s);
  INSERT INTO registry_private.v2_review_evidence(case_id,case_version,actor_id,request_id,decision,evidence) VALUES(c.id,c.version,a,p_request_id,p_decision,evidence_checked);
 END IF;
 IF p_decision='approve_identity_change' THEN
  IF c.status<>'pending' OR subject_now IS DISTINCT FROM c.subject_snapshot
    OR c.incoming_payload->>'parish' IS DISTINCT FROM subject_now->>'parish'
   THEN RAISE EXCEPTION 'Correction target stale or transfer requires review' USING ERRCODE='42501'; END IF;
  mid:=c.target_member_id;
  INSERT INTO registry_private.identity_write_permits(member_id,actor_id,transaction_id,identity_payload,case_id,case_version,candidate_digest,operation)
  VALUES(mid,a,pg_current_xact_id(),c.incoming_payload,c.id,c.version,registry_private.v2_digest(s),'identity_update');
  UPDATE public.members SET first_name=c.incoming_payload->>'first_name',last_name=c.incoming_payload->>'last_name',
    updated_at=transaction_timestamp() WHERE id=mid;
  IF NOT FOUND OR EXISTS(SELECT 1 FROM registry_private.identity_write_permits WHERE member_id=mid)
   THEN RAISE EXCEPTION 'Correction permit not consumed'; END IF;
  next_status:='resolved';
 ELSIF p_decision='same_person' THEN
  IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(s) e(x) WHERE (x->>'member_id')::uuid=p_target_candidate_id)
   THEN RAISE EXCEPTION 'Select a current candidate' USING ERRCODE='22023'; END IF;
  SELECT * INTO target FROM public.members WHERE id=p_target_candidate_id FOR UPDATE;
  IF NOT FOUND OR registry_private.v2_name_normalize(target.parish)<>registry_private.v2_name_normalize(c.incoming_payload->>'parish')
  THEN RAISE EXCEPTION 'Cross-parish reconciliation requires separate review' USING ERRCODE='42501'; END IF;
  mid:=target.id;
  INSERT INTO public.member_ministries(member_id,ministry,status)
  SELECT mid,x,'Pending Verification' FROM jsonb_array_elements_text(c.incoming_payload->'ministries') e(x)
  ON CONFLICT(member_id,ministry) DO NOTHING;
  PERFORM registry_private.registry_sync_member_mirror_v1(mid);
  next_status:='resolved';
 ELSIF p_decision='different_person' THEN
  o:=registry_private.v2_create(a,c.incoming_payload,c.id,c.version,s);
  mid:=(o->>'member_id')::uuid; next_status:='resolved';
 ELSIF p_decision='discard' THEN next_status:='discarded';
 ELSIF p_decision='refer_transfer' THEN next_status:='referred';
 ELSE next_status:=c.status;
 END IF;
 UPDATE registry_private.identity_review_cases SET status=next_status,version=version+1,result_member_id=mid,
 closed_at=CASE WHEN next_status IN ('resolved','discarded') THEN transaction_timestamp() ELSE NULL END
 WHERE id=c.id RETURNING * INTO c;
 PERFORM registry_private.v2_snapshot(c.id,c.version,s);
 PERFORM registry_private.v2_event(c.id,c.version,a,p_decision,r,mid);
 IF c.source='legacy' AND next_status IN ('resolved','discarded') THEN
  UPDATE public.duplicate_flags SET resolved=true WHERE id=c.legacy_flag_id AND resolved IS NOT TRUE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Legacy flag was not reconciled'; END IF;
 END IF;
 o:=jsonb_build_object('status',CASE WHEN p_decision='hold' THEN 'held' ELSE next_status END,
 'case_id',c.id,'version',c.version,'member_id',mid);
 RETURN registry_private.v2_record(a,p_request_id,d,o);
END $$;
-- Old signature cannot bypass the new requirement. Holds/referrals remain
-- possible; all terminal decisions need the structured entrypoint.
CREATE OR REPLACE FUNCTION public.registry_resolve_identity_review_v2(p_request_id uuid,p_case_id uuid,p_expected_version integer,p_decision text,p_target_candidate_id uuid,p_reason text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path='' AS $$
BEGIN
 PERFORM registry_private.v2_actor(true);
 IF p_decision NOT IN ('hold','refer_transfer') THEN RAISE EXCEPTION 'Structured evidence resolution required' USING ERRCODE='42501'; END IF;
 RETURN public.registry_resolve_identity_review_with_evidence_v2(p_request_id,p_case_id,p_expected_version,p_decision,p_target_candidate_id,p_reason,NULL);
END $$;

CREATE OR REPLACE FUNCTION public.registry_admin_member_write_v1(p_action text, p_data jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_actor uuid := auth.uid();
  v_id uuid;
  v_assignment_id uuid;
  v_member public.members%ROWTYPE;
  v_existing public.member_ministries%ROWTYPE;
  v_item jsonb;
  v_rows jsonb := '[]'::jsonb;
  v_result jsonb;
  v_ministries text[];
  v_seen text[] := ARRAY[]::text[];
  v_ministry text;
  v_status text;
  v_first text;
  v_last text;
  v_parish text;
  v_notes text;
  v_service_year integer;
  v_path text;
  v_old_path text;
  v_current_date date := (transaction_timestamp() AT TIME ZONE 'Asia/Manila')::date;
  v_new_expiration date;
  v_count integer;
  v_batch uuid;
  v_valid_ministries constant text[] := ARRAY[
    'Mother Butler Guild','Ministry of Greeters and Collectors',
    'Extraordinary Ministers of Holy Communion',
    'Ministry of Lectors and Commentators',
    'Ministry of Liturgical Music','Ministry of Altar Servers'
  ];
BEGIN
  IF v_actor IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501';
  END IF;
  PERFORM 1 FROM registry_private.registration_administrators a
    WHERE a.user_id=v_actor AND a.active=true AND a.revoked_at IS NULL
    FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Administrator authorization required' USING ERRCODE='42501';
  END IF;
  -- Disposable cutover: no unreviewed legacy intake or merge/flag resolution.
  IF p_action IN ('create','create_batch','merge','flag_duplicate','import_begin','import_finish','delete') THEN
    RAISE EXCEPTION 'Registry client update required for this operation' USING ERRCODE='42501';
  END IF;
  IF p_data IS NULL OR jsonb_typeof(p_data)<>'object' THEN
    RAISE EXCEPTION 'Expected JSON object' USING ERRCODE='22023';
  END IF;

  IF p_action IN ('create','create_batch','merge','save')
    AND p_data ? 'ministries' THEN
    IF jsonb_typeof(p_data->'ministries')<>'array' THEN
      RAISE EXCEPTION 'Ministries must be an array' USING ERRCODE='22023';
    END IF;
    SELECT array_agg(DISTINCT item) INTO v_ministries
      FROM jsonb_array_elements_text(p_data->'ministries') AS m(item);
    IF v_ministries IS NULL OR cardinality(v_ministries)>6 OR
       EXISTS(SELECT 1 FROM unnest(v_ministries) AS m(value)
              WHERE NOT (m.value=ANY(v_valid_ministries))) THEN
      RAISE EXCEPTION 'Select one or more recognized ministries' USING ERRCODE='22023';
    END IF;
  END IF;

  IF p_action='create' THEN
    v_first:=trim(coalesce(p_data->>'first_name',''));
    v_last:=trim(coalesce(p_data->>'last_name',''));
    v_parish:=trim(coalesce(p_data->>'parish',''));
    v_notes:=nullif(trim(coalesce(p_data->>'notes','')),'');
    v_service_year:=(p_data->>'service_year')::integer;
    IF v_first='' OR v_last='' OR v_parish='' OR
       length(v_first)>160 OR length(v_last)>160 OR length(v_parish)>200 OR
       length(coalesce(v_notes,''))>4000 OR
       v_service_year IS NULL OR v_service_year NOT BETWEEN 1900 AND 2100 OR
       v_ministries IS NULL THEN
      RAISE EXCEPTION 'Invalid member name, parish, year, notes or ministries'
        USING ERRCODE='22023';
    END IF;
    INSERT INTO public.members (
      first_name,last_name,parish,ministries,service_year,status,uid,notes
    ) VALUES (
      v_first,v_last,v_parish,v_ministries,v_service_year,
      'Pending Verification','PENDING',v_notes
    ) RETURNING * INTO v_member;
    INSERT INTO public.member_ministries(member_id,ministry,status)
      SELECT v_member.id,ministry,'Pending Verification'
      FROM unnest(v_ministries) AS selected(ministry);
    RETURN jsonb_build_object('member',to_jsonb(v_member),'id',v_member.id);
  END IF;

  IF p_action='create_batch' THEN
    IF jsonb_typeof(p_data->'rows')<>'array' OR
       jsonb_array_length(p_data->'rows') NOT BETWEEN 1 AND 100 THEN
      RAISE EXCEPTION 'Batch must contain between 1 and 100 members'
        USING ERRCODE='22023';
    END IF;
    FOR v_item IN SELECT value FROM jsonb_array_elements(p_data->'rows') LOOP
      BEGIN
        v_result:=public.registry_admin_member_write_v1('create',v_item);
        v_rows:=v_rows || jsonb_build_array(jsonb_build_object(
          'status','created','id',v_result->>'id'));
      EXCEPTION WHEN unique_violation THEN
        v_rows:=v_rows || jsonb_build_array(jsonb_build_object(
          'status','duplicate','error','Duplicate member'));
      WHEN OTHERS THEN
        v_rows:=v_rows || jsonb_build_array(jsonb_build_object(
          'status','error','error',SQLERRM,'code',SQLSTATE));
      END;
    END LOOP;
    RETURN jsonb_build_object('rows',v_rows);
  END IF;

  IF p_action IN ('merge','save','delete','document','renew','activate','detach','set_status') THEN
    v_id:=(p_data->>'member_id')::uuid;
    IF v_id IS NULL THEN
      RAISE EXCEPTION 'A member ID is required' USING ERRCODE='22023';
    END IF;
    SELECT * INTO v_member FROM public.members WHERE id=v_id FOR UPDATE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Member not found' USING ERRCODE='22023';
    END IF;
  END IF;

  IF p_action='merge' THEN
    IF v_ministries IS NULL THEN
      RAISE EXCEPTION 'Choose at least one recognized ministry' USING ERRCODE='22023';
    END IF;
    INSERT INTO public.member_ministries(member_id,ministry,status)
      SELECT v_id,ministry,'Pending Verification'
      FROM unnest(v_ministries) AS selected(ministry)
      ON CONFLICT (member_id,ministry) DO NOTHING;
    PERFORM registry_private.registry_sync_member_mirror_v1(v_id);
    RETURN jsonb_build_object('member_id',v_id,'merged',true);
  END IF;

  IF p_action='save' THEN
    v_first:=CASE WHEN p_data ? 'first_name'
      THEN trim(coalesce(p_data->>'first_name','')) ELSE v_member.first_name END;
    v_last:=CASE WHEN p_data ? 'last_name'
      THEN trim(coalesce(p_data->>'last_name','')) ELSE v_member.last_name END;
    v_parish:=CASE WHEN p_data ? 'parish'
      THEN trim(coalesce(p_data->>'parish','')) ELSE v_member.parish END;
    v_notes:=CASE WHEN p_data ? 'notes'
      THEN nullif(trim(coalesce(p_data->>'notes','')),'') ELSE v_member.notes END;
    IF v_first='' OR v_last='' OR v_parish='' OR
      length(v_first)>160 OR length(v_last)>160 OR length(v_parish)>200 OR
      length(coalesce(v_notes,''))>4000 THEN
      RAISE EXCEPTION 'Invalid member name, parish or notes' USING ERRCODE='22023';
    END IF;
    UPDATE public.members SET first_name=v_first,last_name=v_last,
      parish=v_parish,notes=v_notes,updated_at=transaction_timestamp()
    WHERE id=v_id;

    IF p_data ? 'memberships' OR p_data ? 'ministries' THEN
      IF p_data ? 'memberships' THEN
        IF jsonb_typeof(p_data->'memberships')<>'array' THEN
          RAISE EXCEPTION 'Membership drafts must be an array' USING ERRCODE='22023';
        END IF;
        v_rows:=p_data->'memberships';
      ELSE
        v_rows:='[]'::jsonb;
        FOR v_ministry IN SELECT unnest(v_ministries) LOOP
          v_rows:=v_rows || jsonb_build_array(jsonb_build_object('ministry',v_ministry));
        END LOOP;
      END IF;
      IF jsonb_array_length(v_rows) NOT BETWEEN 1 AND 6 THEN
        RAISE EXCEPTION 'Choose between one and six ministries'
          USING ERRCODE='22023';
      END IF;

      FOR v_item IN SELECT value FROM jsonb_array_elements(v_rows) LOOP
        v_ministry:=v_item->>'ministry';
        IF v_ministry IS NULL OR NOT (v_ministry=ANY(v_valid_ministries))
          OR v_ministry=ANY(v_seen) THEN
          RAISE EXCEPTION 'Invalid or duplicate ministry assignment'
            USING ERRCODE='22023';
        END IF;
        v_seen:=array_append(v_seen,v_ministry);
        SELECT * INTO v_existing FROM public.member_ministries
          WHERE member_id=v_id AND ministry=v_ministry FOR UPDATE;
        IF FOUND THEN
          IF v_item ? 'id' AND nullif(v_item->>'id','') IS NOT NULL AND
             (v_item->>'id')::uuid<>v_existing.id THEN
            RAISE EXCEPTION 'Ministry assignment ID mismatch' USING ERRCODE='22023';
          END IF;
          v_status:=coalesce(v_item->>'status',v_existing.status);
          IF v_status NOT IN ('Pending Verification','New','Renewed','Inactive') THEN
            RAISE EXCEPTION 'Invalid ministry status' USING ERRCODE='22023';
          END IF;
          IF v_status<>v_existing.status AND v_status IN ('New','Renewed') THEN
            RAISE EXCEPTION 'Use document-backed ministry verification/renewal, not direct status editing'
              USING ERRCODE='22023';
          END IF;
          -- Historical validity cannot be rewritten via the generic edit screen.
          IF v_status IN ('New','Renewed') AND (
            (v_item ? 'start_date' AND
             coalesce(v_item->>'start_date','') IS DISTINCT FROM
             coalesce(v_existing.start_date::text,'')) OR
            (v_item ? 'renewal_date' AND
             coalesce(v_item->>'renewal_date','') IS DISTINCT FROM
             coalesce(v_existing.renewal_date::text,'')) OR
            (v_item ? 'expiration_date' AND
             coalesce(v_item->>'expiration_date','') IS DISTINCT FROM
             coalesce(v_existing.expiration_date::text,''))
          ) THEN
            RAISE EXCEPTION 'Verified ministry validity dates are read-only here'
              USING ERRCODE='22023';
          END IF;
          IF v_status<>v_existing.status THEN
            UPDATE public.member_ministries SET status=v_status,
              start_date=CASE WHEN v_status='Pending Verification' THEN NULL ELSE start_date END,
              renewal_date=CASE WHEN v_status='Pending Verification' THEN NULL ELSE renewal_date END,
              expiration_date=CASE WHEN v_status='Pending Verification' THEN NULL ELSE expiration_date END
            WHERE id=v_existing.id;
          END IF;
        ELSE
          RAISE EXCEPTION 'New ministry assignment requires supervised intake; legacy save cannot add assignments' USING ERRCODE='42501';
          IF coalesce(v_item->>'status','Pending Verification')<>'Pending Verification' THEN
            RAISE EXCEPTION 'New ministry assignments start as Pending Verification'
              USING ERRCODE='22023';
          END IF;
          INSERT INTO public.member_ministries(member_id,ministry,status)
            VALUES(v_id,v_ministry,'Pending Verification');
        END IF;
      END LOOP;
      FOR v_existing IN SELECT * FROM public.member_ministries
        WHERE member_id=v_id AND NOT (ministry=ANY(v_seen)) FOR UPDATE LOOP
        IF v_existing.status<>'Pending Verification'
           OR v_existing.document_url IS NOT NULL
           OR v_existing.archived_documents<>'[]'::jsonb
           OR EXISTS (SELECT 1 FROM public.recommendation_renewal_memberships h
                      WHERE h.member_ministry_id=v_existing.id) THEN
          RAISE EXCEPTION 'Verified, documented or historical ministry assignments cannot be removed here'
            USING ERRCODE='22023';
        END IF;
        DELETE FROM public.member_ministries WHERE id=v_existing.id;
      END LOOP;
      PERFORM registry_private.registry_sync_member_mirror_v1(v_id);
    END IF;
    IF p_data ? 'status' AND (p_data->>'status') IS DISTINCT FROM v_member.status THEN
      v_status:=p_data->>'status';
      IF v_status NOT IN ('Pending Verification','Inactive') THEN
        RAISE EXCEPTION 'New/Renewed requires ministry-specific letter verification'
          USING ERRCODE='22023';
      END IF;
      UPDATE public.member_ministries SET
        status=v_status,
        start_date=CASE WHEN v_status='Pending Verification' THEN NULL ELSE start_date END,
        expiration_date=CASE WHEN v_status='Pending Verification' THEN NULL ELSE expiration_date END,
        renewal_date=CASE WHEN v_status='Pending Verification' THEN NULL ELSE renewal_date END
      WHERE member_id=v_id;
      PERFORM registry_private.registry_sync_member_mirror_v1(v_id);
    END IF;
    RETURN jsonb_build_object('member_id',v_id,'saved',true);
  END IF;

  IF p_action='set_status' THEN
    v_status:=p_data->>'status';
    IF v_status NOT IN ('Pending Verification','Inactive') THEN
      RAISE EXCEPTION 'Approve individual ministries only through document-backed verification'
        USING ERRCODE='22023';
    END IF;
    UPDATE public.member_ministries SET
      status=v_status,
      start_date=CASE WHEN v_status='Pending Verification' THEN NULL ELSE start_date END,
      expiration_date=CASE WHEN v_status='Pending Verification' THEN NULL ELSE expiration_date END,
      renewal_date=CASE WHEN v_status='Pending Verification' THEN NULL ELSE renewal_date END
    WHERE member_id=v_id;
    PERFORM registry_private.registry_sync_member_mirror_v1(v_id);
    RETURN (SELECT to_jsonb(m) FROM public.members m WHERE id=v_id);
  END IF;

  IF p_action='document' THEN
    v_path:=nullif(trim(coalesce(p_data->>'document_path','')),'');
    IF v_path IS NOT NULL THEN
      IF left(v_path,length(v_id::text)+1)<>(v_id::text || '/') OR
         NOT EXISTS(SELECT 1 FROM storage.objects o WHERE o.bucket_id='member-documents'
           AND o.name=v_path) THEN
        RAISE EXCEPTION 'The private legacy member document was not uploaded'
          USING ERRCODE='22023';
      END IF;
    END IF;
    UPDATE public.members SET document_url=v_path,updated_at=transaction_timestamp()
    WHERE id=v_id;
    RETURN jsonb_build_object('member_id',v_id,'document_url',v_path);
  END IF;

  IF p_action IN ('renew','activate','detach') THEN
    v_assignment_id:=(p_data->>'membership_id')::uuid;
    IF v_assignment_id IS NULL THEN
      RAISE EXCEPTION 'Ministry assignment ID required' USING ERRCODE='22023';
    END IF;
    SELECT * INTO v_existing FROM public.member_ministries
      WHERE id=v_assignment_id AND member_id=v_id FOR UPDATE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Assignment does not belong to this member'
        USING ERRCODE='22023';
    END IF;
    v_old_path:=v_existing.document_url;

    IF p_action IN ('renew','activate') THEN
      v_path:=nullif(trim(coalesce(p_data->>'document_path','')),'');
      IF (p_action='renew' AND v_existing.status NOT IN ('New','Renewed')) OR
         (p_action='activate' AND v_existing.status<>'Pending Verification') OR
         v_path IS NULL OR
         left(v_path,length('verification/' || v_id || '/' || v_assignment_id || '/')) <>
           ('verification/' || v_id || '/' || v_assignment_id || '/') OR
         NOT EXISTS (SELECT 1 FROM storage.objects o
           WHERE o.bucket_id='member-documents' AND o.name=v_path) THEN
        RAISE EXCEPTION 'Eligible ministry and uploaded private renewal letter required'
          USING ERRCODE='22023';
      END IF;
      v_new_expiration:=(v_current_date + interval '1 year')::date;
      v_status:=CASE WHEN p_action='activate' THEN 'New' ELSE 'Renewed' END;
      UPDATE public.member_ministries SET status=v_status,
        start_date=CASE WHEN p_action='activate' THEN v_current_date ELSE start_date END,
        renewal_date=CASE WHEN p_action='renew' THEN v_current_date ELSE NULL END,
        expiration_date=v_new_expiration,
        document_url=v_path,document_uploaded_at=transaction_timestamp(),
        archived_documents=CASE WHEN v_old_path IS NULL THEN archived_documents
          ELSE archived_documents || jsonb_build_array(jsonb_build_object(
            'document_url',v_old_path,
            'uploaded_at',v_existing.document_uploaded_at,
            'archived_at',transaction_timestamp(),
            'expiration_date',v_existing.expiration_date,
            'ministry',v_existing.ministry
          )) END
      WHERE id=v_assignment_id;
      UPDATE public.members SET document_url=v_path WHERE id=v_id;
      PERFORM registry_private.registry_sync_member_mirror_v1(v_id);
      RETURN jsonb_build_object('member_id',v_id,'membership_id',v_assignment_id,
        'status',v_status,'expires_on',v_new_expiration);
    END IF;

    -- Detach retains the physical evidence object. Never delete Storage first.
    UPDATE public.member_ministries SET status='Pending Verification',
      start_date=NULL,renewal_date=NULL,expiration_date=NULL,
      document_url=NULL,document_uploaded_at=NULL,
      archived_documents=CASE WHEN v_old_path IS NULL THEN archived_documents
        ELSE archived_documents || jsonb_build_array(jsonb_build_object(
          'document_url',v_old_path,
          'uploaded_at',v_existing.document_uploaded_at,
          'archived_at',transaction_timestamp(),
          'expiration_date',v_existing.expiration_date,
          'ministry',v_existing.ministry
        )) END
    WHERE id=v_assignment_id;
    IF v_member.document_url=v_old_path AND v_old_path IS NOT NULL THEN
      UPDATE public.members SET document_url=NULL WHERE id=v_id;
    END IF;
    PERFORM registry_private.registry_sync_member_mirror_v1(v_id);
    RETURN jsonb_build_object('member_id',v_id,'detached',true,'evidence_retained',true);
  END IF;

  IF p_action='delete' THEN
    IF v_member.document_url IS NOT NULL OR v_member.archived_documents<>'[]'::jsonb
       OR EXISTS(SELECT 1 FROM public.member_ministries mm WHERE mm.member_id=v_id
                 AND (mm.status<>'Pending Verification' OR mm.document_url IS NOT NULL
                 OR mm.archived_documents<>'[]'::jsonb))
       OR EXISTS(SELECT 1 FROM public.recommendation_renewal_memberships rr
                 WHERE rr.member_id=v_id)
       OR EXISTS(SELECT 1 FROM public.certificate_downloads c WHERE c.member_id=v_id)
       OR EXISTS(SELECT 1 FROM public.duplicate_flags f WHERE f.existing_member_id=v_id)
       OR EXISTS(SELECT 1 FROM public.name_correction_requests n WHERE n.member_id=v_id)
       OR EXISTS(SELECT 1 FROM public.public_reports r WHERE r.member_id=v_id)
       OR EXISTS(SELECT 1 FROM storage.objects o
         WHERE o.bucket_id='member-documents' AND (
           left(o.name,length(v_id::text)+1)=v_id::text||'/' OR
           left(o.name,length('verification/'||v_id::text||'/'))=
             'verification/'||v_id::text||'/'
         )) THEN
      RAISE EXCEPTION 'This record has evidence or dependent history; use a reviewed reconciliation process'
        USING ERRCODE='22023';
    END IF;
    DELETE FROM public.members WHERE id=v_id;
    RETURN jsonb_build_object('member_id',v_id,'deleted',true);
  END IF;

  IF p_action='flag_duplicate' THEN
    v_id:=(p_data->>'existing_member_id')::uuid;
    IF v_id IS NULL OR NOT EXISTS(SELECT 1 FROM public.members WHERE id=v_id) OR
       jsonb_typeof(p_data->'incoming_data')<>'object' OR
       jsonb_typeof(p_data->'incoming_ministries')<>'array' THEN
      RAISE EXCEPTION 'Valid existing member and incoming duplicate are required'
        USING ERRCODE='22023';
    END IF;
    SELECT array_agg(DISTINCT x) INTO v_ministries
      FROM jsonb_array_elements_text(p_data->'incoming_ministries') AS m(x);
    IF v_ministries IS NULL OR cardinality(v_ministries)>6 OR
       EXISTS(SELECT 1 FROM unnest(v_ministries) AS m(x)
              WHERE NOT (m.x=ANY(v_valid_ministries))) THEN
      RAISE EXCEPTION 'Invalid duplicate ministry list' USING ERRCODE='22023';
    END IF;
    -- Only the production-common columns are used: staging has extra legacy
    -- descriptive fields that do NOT exist in production.
    INSERT INTO public.duplicate_flags(existing_member_id,incoming_data,resolved)
    VALUES(v_id,p_data->'incoming_data',false)
    RETURNING id INTO v_batch;
    RETURN jsonb_build_object('id',v_batch,'flagged',true);
  END IF;

  IF p_action='import_begin' THEN
    IF coalesce(p_data->>'file_hash','') !~ '^[a-fA-F0-9]{64}$' OR
       length(coalesce(p_data->>'file_name',''))>240 OR
       (p_data->>'row_count')::integer NOT BETWEEN 1 AND 3000 OR
       (p_data->>'duplicates_routed')::integer NOT BETWEEN 0 AND 3000 THEN
      RAISE EXCEPTION 'Invalid import batch metadata' USING ERRCODE='22023';
    END IF;
    INSERT INTO public.import_batches(file_hash,file_name,row_count,unique_inserted,
      duplicates_routed,status)
    VALUES(lower(p_data->>'file_hash'),p_data->>'file_name',
      (p_data->>'row_count')::integer,0,
      (p_data->>'duplicates_routed')::integer,'processing')
    ON CONFLICT (file_hash) DO NOTHING RETURNING id INTO v_batch;
    RETURN jsonb_build_object('id',v_batch,'already_imported',v_batch IS NULL);
  END IF;

  IF p_action='import_finish' THEN
    v_batch:=(p_data->>'batch_id')::uuid;
    v_count:=(p_data->>'unique_inserted')::integer;
    UPDATE public.import_batches SET unique_inserted=v_count,
      status='completed',completed_at=transaction_timestamp()
    WHERE id=v_batch AND status='processing' AND
      v_count BETWEEN 0 AND row_count
    RETURNING id INTO v_batch;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Import batch not found, finalized or invalid result count'
        USING ERRCODE='22023';
    END IF;
    RETURN jsonb_build_object('id',v_batch,'completed',true);
  END IF;

  RAISE EXCEPTION 'Unknown administrator member-write operation'
    USING ERRCODE='22023';
END
$function$
;

-- Strengthen ledger JSON shape (L01 early fix); historical fixture rows checked.
ALTER TABLE registry_private.v2_import_rows ADD CHECK (
 jsonb_typeof(outcome)='object' AND outcome ? 'status' AND
 jsonb_typeof(outcome->'status')='string' AND outcome->>'status' IN ('created','review_required','rejected'));
DO $priv$ DECLARE f record; BEGIN
 FOR f IN SELECT p.oid::regprocedure AS signature FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
 WHERE n.nspname='registry_private' AND left(p.proname,3)='v2_'
 LOOP EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC,anon,authenticated',f.signature); END LOOP;
END $priv$;
REVOKE ALL ON FUNCTION public.registry_get_review_evidence_options_v2(uuid,integer),
 public.registry_resolve_identity_review_with_evidence_v2(uuid,uuid,integer,text,uuid,text,jsonb) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.registry_get_review_evidence_options_v2(uuid,integer),
 public.registry_resolve_identity_review_with_evidence_v2(uuid,uuid,integer,text,uuid,text,jsonb) TO authenticated;
COMMIT;
