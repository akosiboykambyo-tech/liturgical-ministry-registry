-- REVIEW ONLY. No Production or existing TEST execution.
-- Source of ordered tranche 15 in rc1-consolidated-operational.CANDIDATE.sql.
BEGIN;
DO $$ BEGIN
 IF to_regclass('registry_private.v2_disposable_fixture') IS NULL
 OR NOT EXISTS(SELECT 1 FROM registry_private.v2_disposable_fixture WHERE marker='synthetic-rc1-v2')
 THEN RAISE EXCEPTION 'Disposable fixture required'; END IF;
END $$;
DO $prerequisite$ BEGIN
 IF to_regclass('registry_private.v2_launch_staff_appointments') IS NULL OR to_regclass('registry_private.v2_review_evidence') IS NULL
 OR to_regclass('registry_private.v2_case_investigations') IS NOT NULL THEN RAISE EXCEPTION 'Operational tranche prerequisite failed'; END IF;
END $prerequisite$;
-- Commission rule confirmed 2026-12-26: the Registry administrator may decide a
-- similar-name case, including one they submitted, ONLY after a documented
-- investigation and a recorded Commission approval. A shared name alone never
-- decides a case. Without a complete record the case stays on hold.
-- Record what was checked; never copies or numbers of identity documents.
CREATE TABLE registry_private.v2_case_investigations(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 case_id uuid NOT NULL REFERENCES registry_private.identity_review_cases(id) ON DELETE RESTRICT,
 case_version integer NOT NULL CHECK(case_version>0),
 actor_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
 decided_own_submission boolean NOT NULL,
 request_id uuid NOT NULL,
 decision text NOT NULL CHECK(decision IN ('same_person','different_person','approve_identity_change','approve_transfer')),
 target_member_id uuid REFERENCES public.members(id) ON DELETE RESTRICT,
 transferred_on date,
 parish_contacts jsonb NOT NULL CHECK(jsonb_typeof(parish_contacts)='array' AND jsonb_array_length(parish_contacts)>0),
 compared_member_ids uuid[] NOT NULL,
 identity_proof text NOT NULL CHECK(identity_proof IN ('birth_record_seen','baptismal_record_seen','valid_id_seen','parish_record_compared')),
 identity_confirmed_on date NOT NULL,
 priest_name text NOT NULL CHECK(length(priest_name) BETWEEN 3 AND 160),
 priest_recommended_on date NOT NULL,
 approval_reference text NOT NULL CHECK(length(approval_reference) BETWEEN 3 AND 160),
 approved_on date NOT NULL,
 recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 UNIQUE(case_id,case_version),
 UNIQUE(actor_id,request_id),
 CHECK(identity_confirmed_on<=approved_on AND priest_recommended_on<=approved_on),
 CHECK((decision='different_person')=(target_member_id IS NULL)),
 CHECK((decision='approve_transfer')=(transferred_on IS NOT NULL))
);
ALTER TABLE registry_private.v2_case_investigations ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON registry_private.v2_case_investigations FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER v2_case_investigations_immutable BEFORE UPDATE OR DELETE ON registry_private.v2_case_investigations
 FOR EACH ROW EXECUTE FUNCTION registry_private.v2_forbid_destructive();
CREATE TRIGGER v2_case_investigations_no_truncate BEFORE TRUNCATE ON registry_private.v2_case_investigations
 FOR EACH STATEMENT EXECUTE FUNCTION registry_private.v2_forbid_destructive();

ALTER TABLE registry_private.identity_review_events DROP CONSTRAINT identity_review_events_event_type_check,
 ADD CONSTRAINT identity_review_events_event_type_check CHECK(event_type IN ('submitted','refreshed','same_person','different_person','discard','hold','refer_transfer','approve_identity_change','approve_transfer'));
ALTER TABLE registry_private.identity_write_permits DROP CONSTRAINT identity_write_permits_operation_check,
 ADD CONSTRAINT identity_write_permits_operation_check CHECK(operation IN ('create','identity_update','transfer'));
-- One main parish, one Registry ID. Each change of parish leaves a permanent row.
-- No reason for leaving is stored here.
CREATE TABLE registry_private.v2_parish_history(
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 member_id uuid NOT NULL REFERENCES public.members(id) ON DELETE RESTRICT,
 kind text NOT NULL CHECK(kind IN ('transfer','correction')),
 from_parish text NOT NULL,
 to_parish text NOT NULL,
 transferred_on date,
 case_id uuid NOT NULL UNIQUE REFERENCES registry_private.identity_review_cases(id) ON DELETE RESTRICT,
 actor_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
 recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 CHECK(from_parish<>to_parish),
 CHECK((kind='transfer')=(transferred_on IS NOT NULL))
);
CREATE INDEX v2_parish_history_member_idx ON registry_private.v2_parish_history(member_id,id);
ALTER TABLE registry_private.v2_parish_history ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON registry_private.v2_parish_history FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER v2_parish_history_immutable BEFORE UPDATE OR DELETE ON registry_private.v2_parish_history
 FOR EACH ROW EXECUTE FUNCTION registry_private.v2_forbid_destructive();
CREATE TRIGGER v2_parish_history_no_truncate BEFORE TRUNCATE ON registry_private.v2_parish_history
 FOR EACH STATEMENT EXECUTE FUNCTION registry_private.v2_forbid_destructive();

-- Every parish that must be contacted: the incoming one, each possible match,
-- the record being corrected and each similar case that is still open.
CREATE FUNCTION registry_private.v2_required_parishes(c registry_private.identity_review_cases,s jsonb,related uuid[]) RETURNS text[]
LANGUAGE sql STABLE SET search_path='' AS $$
 SELECT coalesce(array_agg(q.parish ORDER BY q.parish),'{}'::text[]) FROM (
  SELECT DISTINCT ON (registry_private.v2_name_normalize(x.parish)) btrim(x.parish) AS parish FROM (
   SELECT c.incoming_payload->>'parish' AS parish
   UNION ALL SELECT c.subject_snapshot->>'parish'
   UNION ALL SELECT e.value->>'parish' FROM jsonb_array_elements(s) e
   UNION ALL SELECT r.incoming_payload->>'parish' FROM registry_private.identity_review_cases r WHERE r.id=ANY(related)
  ) x WHERE registry_private.v2_name_normalize(x.parish)<>'' ORDER BY registry_private.v2_name_normalize(x.parish),btrim(x.parish)
 ) q
$$;
CREATE FUNCTION registry_private.v2_investigation_date(p jsonb,k text) RETURNS date
LANGUAGE plpgsql STABLE SET search_path='' AS $$
DECLARE d date; today date:=(transaction_timestamp() AT TIME ZONE 'Asia/Manila')::date;
BEGIN
 IF jsonb_typeof(p->k) IS DISTINCT FROM 'string' OR p->>k !~ '^\d{4}-\d{2}-\d{2}$'
 THEN RAISE EXCEPTION 'Investigation date required: %',k USING ERRCODE='22023'; END IF;
 BEGIN d:=(p->>k)::date; EXCEPTION WHEN OTHERS THEN
  RAISE EXCEPTION 'Investigation date is invalid: %',k USING ERRCODE='22023'; END;
 IF d>today THEN RAISE EXCEPTION 'Investigation date is in the future: %',k USING ERRCODE='22023'; END IF;
 IF d<today-365 THEN RAISE EXCEPTION 'Investigation date is more than one year old: %',k USING ERRCODE='22023'; END IF;
 RETURN d;
END $$;
-- Enforced here, not only on screen. Returns the cleaned record.
CREATE FUNCTION registry_private.v2_check_investigation(c registry_private.identity_review_cases,s jsonb,related uuid[],p jsonb) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path='' AS $$
DECLARE item jsonb; contacts jsonb:='[]'; seen text[]:='{}'; needed text[]; compared uuid[]; expected uuid[];
 approved date; confirmed date; recommended date; contacted date; n text;
BEGIN
 IF p IS NULL OR jsonb_typeof(p) IS DISTINCT FROM 'object' OR EXISTS(SELECT 1 FROM jsonb_object_keys(p) k(key) WHERE key NOT IN
  ('parish_contacts','compared_member_ids','identity_proof','identity_confirmed_on','priest_name','priest_recommended_on','approval_reference','approved_on'))
 THEN RAISE EXCEPTION 'Complete investigation record required' USING ERRCODE='22023'; END IF;
 approved:=registry_private.v2_investigation_date(p,'approved_on');
 confirmed:=registry_private.v2_investigation_date(p,'identity_confirmed_on');
 recommended:=registry_private.v2_investigation_date(p,'priest_recommended_on');
 IF confirmed>approved OR recommended>approved
 THEN RAISE EXCEPTION 'Commission approval must come after the checks' USING ERRCODE='22023'; END IF;
 IF approved<(c.submitted_at AT TIME ZONE 'Asia/Manila')::date
 THEN RAISE EXCEPTION 'Commission approval must be for this case, not an earlier approval' USING ERRCODE='22023'; END IF;
 IF coalesce(p->>'identity_proof','') NOT IN ('birth_record_seen','baptismal_record_seen','valid_id_seen','parish_record_compared')
 THEN RAISE EXCEPTION 'Proof of identity required; a matching name is not proof' USING ERRCODE='22023'; END IF;
 IF jsonb_typeof(p->'priest_name') IS DISTINCT FROM 'string' OR length(btrim(p->>'priest_name')) NOT BETWEEN 3 AND 160
 THEN RAISE EXCEPTION 'Priest recommendation required' USING ERRCODE='22023'; END IF;
 IF jsonb_typeof(p->'approval_reference') IS DISTINCT FROM 'string' OR length(btrim(p->>'approval_reference')) NOT BETWEEN 3 AND 160
 THEN RAISE EXCEPTION 'Commission approval reference required' USING ERRCODE='22023'; END IF;
 IF jsonb_typeof(p->'parish_contacts') IS DISTINCT FROM 'array' OR jsonb_array_length(p->'parish_contacts') NOT BETWEEN 1 AND 100
 THEN RAISE EXCEPTION 'Parish contacts required' USING ERRCODE='22023'; END IF;
 FOR item IN SELECT value FROM jsonb_array_elements(p->'parish_contacts') LOOP
  IF jsonb_typeof(item) IS DISTINCT FROM 'object'
   OR EXISTS(SELECT 1 FROM jsonb_object_keys(item) k(key) WHERE key NOT IN ('parish','contact','contacted_on'))
   OR jsonb_typeof(item->'parish') IS DISTINCT FROM 'string' OR jsonb_typeof(item->'contact') IS DISTINCT FROM 'string'
   OR length(btrim(item->>'contact')) NOT BETWEEN 3 AND 160
  THEN RAISE EXCEPTION 'Record who was contacted in each parish' USING ERRCODE='22023'; END IF;
  contacted:=registry_private.v2_investigation_date(item,'contacted_on');
  IF contacted>approved THEN RAISE EXCEPTION 'Commission approval must come after the checks' USING ERRCODE='22023'; END IF;
  n:=registry_private.v2_name_normalize(item->>'parish');
  IF n=ANY(seen) THEN RAISE EXCEPTION 'Parish listed twice' USING ERRCODE='22023'; END IF;
  seen:=array_append(seen,n);
  contacts:=contacts||jsonb_build_array(jsonb_build_object('parish',btrim(item->>'parish'),'contact',btrim(item->>'contact'),'contacted_on',contacted));
 END LOOP;
 SELECT coalesce(array_agg(registry_private.v2_name_normalize(x)),'{}'::text[]) INTO needed
 FROM unnest(registry_private.v2_required_parishes(c,s,related)) x;
 IF NOT (seen @> needed AND needed @> seen)
 THEN RAISE EXCEPTION 'Contact every parish listed for this case' USING ERRCODE='22023'; END IF;
 IF jsonb_typeof(p->'compared_member_ids') IS DISTINCT FROM 'array' OR EXISTS(
  SELECT 1 FROM jsonb_array_elements(p->'compared_member_ids') x WHERE jsonb_typeof(x)<>'string' OR x#>>'{}' !~ '^[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}$')
 THEN RAISE EXCEPTION 'Compare every possible match' USING ERRCODE='22023'; END IF;
 SELECT coalesce(array_agg(x::uuid ORDER BY x::uuid),'{}'::uuid[]) INTO compared FROM jsonb_array_elements_text(p->'compared_member_ids') x;
 SELECT coalesce(array_agg((x->>'member_id')::uuid ORDER BY (x->>'member_id')::uuid),'{}'::uuid[]) INTO expected FROM jsonb_array_elements(s) e(x);
 IF compared IS DISTINCT FROM expected THEN RAISE EXCEPTION 'Compare every possible match' USING ERRCODE='22023'; END IF;
 RETURN jsonb_build_object('parish_contacts',contacts,'compared_member_ids',to_jsonb(compared),'identity_proof',p->>'identity_proof',
  'identity_confirmed_on',confirmed,'priest_name',btrim(p->>'priest_name'),'priest_recommended_on',recommended,
  'approval_reference',btrim(p->>'approval_reference'),'approved_on',approved);
END $$;

-- The write guard still refuses a self-decided identity change, unless this
-- exact case version has its own investigation by the same administrator.
CREATE FUNCTION registry_private.v2_decision_allowed(c registry_private.identity_review_cases,a uuid,d text) RETURNS boolean
LANGUAGE sql STABLE SET search_path='' AS $$
 SELECT EXISTS(SELECT 1 FROM registry_private.v2_case_investigations i
  WHERE i.case_id=c.id AND i.case_version=c.version AND i.actor_id=a AND i.decision=d)
  OR c.submitted_by<>a
$$;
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
   DELETE FROM registry_private.identity_write_permits
   WHERE member_id=NEW.id AND actor_id=auth.uid() AND transaction_id=pg_current_xact_id()
   AND operation IN ('identity_update','transfer')
   AND identity_payload=jsonb_build_object('first_name',NEW.first_name,'last_name',NEW.last_name,'parish',NEW.parish)
   RETURNING * INTO p;
   -- A parish may change only through this administrator's documented decision
   -- for this member. A separate reviewer alone cannot move someone.
   IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM registry_private.identity_review_cases c
      WHERE c.id=p.case_id AND c.status IN ('pending','referred') AND c.version=p.case_version
       AND registry_private.v2_digest(c.candidate_snapshot)=p.candidate_digest
       AND c.incoming_payload->>'parish'=NEW.parish
       AND (c.operation='create' OR (c.target_member_id=NEW.id AND c.incoming_payload=p.identity_payload
        AND c.subject_snapshot=jsonb_build_object('member_id',OLD.id,'uid',OLD.uid,'first_name',OLD.first_name,'last_name',OLD.last_name,'parish',OLD.parish,'identity_revision',OLD.identity_revision)))
       AND (c.operation='identity_update' OR (p.operation='transfer' AND ROW(NEW.first_name,NEW.last_name) IS NOT DISTINCT FROM ROW(OLD.first_name,OLD.last_name)))
       AND CASE WHEN NEW.parish IS DISTINCT FROM OLD.parish
        THEN EXISTS(SELECT 1 FROM registry_private.v2_case_investigations i WHERE i.case_id=c.id AND i.case_version=c.version
         AND i.actor_id=p.actor_id AND i.target_member_id=NEW.id
         AND i.decision=CASE WHEN p.operation='transfer' THEN 'approve_transfer' ELSE 'approve_identity_change' END)
        ELSE p.operation='identity_update' AND registry_private.v2_decision_allowed(c,p.actor_id,'approve_identity_change') END)
   THEN RAISE EXCEPTION 'Correction or transfer requires a current documented decision' USING ERRCODE='42501'; END IF;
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
 AND c.incoming_payload=p.identity_payload AND registry_private.v2_decision_allowed(c,p.actor_id,'different_person'))
 THEN RAISE EXCEPTION 'Invalid review authorization' USING ERRCODE='42501'; END IF;
 RETURN NEW;
END $$;

CREATE FUNCTION public.registry_decide_identity_case_v2(p_request_id uuid,p_case_id uuid,p_expected_version integer,
 p_decision text,p_target_candidate_id uuid,p_reason text,p_investigation jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path='' AS $$
DECLARE a uuid; c registry_private.identity_review_cases%ROWTYPE; s jsonb; related uuid[]; d text; o jsonb; r text;
 mid uuid; target public.members%ROWTYPE; next_status text; subject_now jsonb; checked jsonb; moved date;
BEGIN
 a:=registry_private.v2_actor(); PERFORM registry_private.v2_lock();
 r:=btrim(p_reason);
 IF p_case_id IS NULL OR p_expected_version IS NULL OR p_expected_version<1 OR p_decision IS NULL
 OR p_decision NOT IN ('same_person','different_person','approve_identity_change','approve_transfer','discard','hold','refer_transfer')
 OR r IS NULL OR length(r) NOT BETWEEN 12 AND 500
 OR (p_decision IN ('discard','hold','refer_transfer') AND p_investigation IS NOT NULL)
 THEN RAISE EXCEPTION 'Invalid case decision' USING ERRCODE='22023'; END IF;
 d:=registry_private.v2_digest(jsonb_build_object('op','decide','case',p_case_id,'version',p_expected_version,
  'decision',p_decision,'target',p_target_candidate_id,'reason',r,'investigation',p_investigation));
 o:=registry_private.v2_replay(a,p_request_id,d); IF o IS NOT NULL THEN RETURN o; END IF;
 SELECT * INTO c FROM registry_private.identity_review_cases WHERE id=p_case_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Review case unavailable' USING ERRCODE='22023'; END IF;
 IF c.status NOT IN ('pending','referred') THEN RAISE EXCEPTION 'Case already closed' USING ERRCODE='22023'; END IF;
 IF c.source='legacy' THEN RAISE EXCEPTION 'Older imported duplicate flags use the legacy workflow' USING ERRCODE='42501'; END IF;
 IF c.version<>p_expected_version THEN
  RETURN registry_private.v2_record(a,p_request_id,d,jsonb_build_object('status','stale','case_id',c.id,'version',c.version)); END IF;
 IF (c.operation='identity_update' AND p_decision IN ('same_person','different_person'))
 OR (c.operation='create' AND p_decision='approve_identity_change')
 THEN RAISE EXCEPTION 'Decision incompatible with case operation' USING ERRCODE='22023'; END IF;
 IF (p_decision='same_person' OR (p_decision='approve_transfer' AND c.operation='create')) IS DISTINCT FROM (p_target_candidate_id IS NOT NULL)
 THEN RAISE EXCEPTION 'Select the existing member for this decision' USING ERRCODE='22023'; END IF;
 -- A referred case ends as a transfer, a corrected entry mistake or a discard.
 IF c.status='referred' AND p_decision NOT IN ('hold','discard','approve_transfer','approve_identity_change')
 THEN RAISE EXCEPTION 'Transfer decision required for this case' USING ERRCODE='42501'; END IF;
 IF c.operation='identity_update' THEN
  subject_now:=registry_private.v2_subject(c.target_member_id,true);
  IF subject_now IS DISTINCT FROM c.subject_snapshot AND p_decision NOT IN ('discard','hold') THEN
   RETURN registry_private.v2_record(a,p_request_id,d,jsonb_build_object('status','stale_subject','case_id',c.id,'version',c.version)); END IF;
 END IF;
 -- A new possible match, or a change to one, always sends the case back.
 s:=registry_private.v2_case_candidates(c.incoming_payload,c.target_member_id);
 related:=registry_private.v2_case_related(c.incoming_payload,c.id,c.target_member_id);
 IF s IS DISTINCT FROM c.candidate_snapshot OR related IS DISTINCT FROM c.related_case_ids THEN
  UPDATE registry_private.identity_review_cases SET version=version+1,candidate_snapshot=s,related_case_ids=related
   WHERE id=c.id RETURNING * INTO c;
  PERFORM registry_private.v2_snapshot(c.id,c.version,s);
  PERFORM registry_private.v2_event(c.id,c.version,a,'refreshed',NULL,NULL);
  RETURN registry_private.v2_record(a,p_request_id,d,jsonb_build_object('status','stale','case_id',c.id,'version',c.version));
 END IF;
 IF p_decision IN ('same_person','different_person','approve_identity_change','approve_transfer') THEN
  IF p_target_candidate_id IS NOT NULL THEN
   IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(s) e(x) WHERE (x->>'member_id')::uuid=p_target_candidate_id)
   THEN RAISE EXCEPTION 'Select a current candidate' USING ERRCODE='22023'; END IF;
   SELECT * INTO target FROM public.members WHERE id=p_target_candidate_id FOR UPDATE;
   IF NOT FOUND THEN RAISE EXCEPTION 'Select a current candidate' USING ERRCODE='22023'; END IF;
  ELSIF c.operation='identity_update' THEN
   SELECT * INTO target FROM public.members WHERE id=c.target_member_id;
  END IF;
  IF p_decision='same_person' AND registry_private.v2_name_normalize(target.parish)<>registry_private.v2_name_normalize(c.incoming_payload->>'parish')
  THEN RAISE EXCEPTION 'Same person in another parish must be recorded as a transfer' USING ERRCODE='42501'; END IF;
  IF p_decision='approve_transfer' THEN
   IF registry_private.v2_name_normalize(target.parish)=registry_private.v2_name_normalize(c.incoming_payload->>'parish')
   THEN RAISE EXCEPTION 'A transfer needs a different parish' USING ERRCODE='22023'; END IF;
   BEGIN
    IF p_investigation->>'transferred_on' !~ '^\d{4}-\d{2}-\d{2}$' THEN RAISE EXCEPTION 'format'; END IF;
    moved:=(p_investigation->>'transferred_on')::date;
   EXCEPTION WHEN OTHERS THEN moved:=NULL; END;
   IF moved IS NULL OR moved>(transaction_timestamp() AT TIME ZONE 'Asia/Manila')::date OR moved<date '1950-01-01'
   THEN RAISE EXCEPTION 'Valid transfer date required' USING ERRCODE='22023'; END IF;
  END IF;
  checked:=registry_private.v2_check_investigation(c,s,related,CASE WHEN p_decision='approve_transfer' THEN p_investigation-'transferred_on' ELSE p_investigation END);
  INSERT INTO registry_private.v2_case_investigations(case_id,case_version,actor_id,decided_own_submission,request_id,decision,target_member_id,transferred_on,
   parish_contacts,compared_member_ids,identity_proof,identity_confirmed_on,priest_name,priest_recommended_on,approval_reference,approved_on)
  VALUES(c.id,c.version,a,c.submitted_by=a,p_request_id,p_decision,target.id,moved,checked->'parish_contacts',
   ARRAY(SELECT x::uuid FROM jsonb_array_elements_text(checked->'compared_member_ids') x),checked->>'identity_proof',
   (checked->>'identity_confirmed_on')::date,checked->>'priest_name',(checked->>'priest_recommended_on')::date,
   checked->>'approval_reference',(checked->>'approved_on')::date);
 END IF;
 IF p_decision='different_person' THEN
  o:=registry_private.v2_create(a,c.incoming_payload,c.id,c.version,s);
  mid:=(o->>'member_id')::uuid; next_status:='resolved';
 ELSIF p_decision='same_person' THEN
  mid:=target.id;
  INSERT INTO public.member_ministries(member_id,ministry,status)
  SELECT mid,x,'Pending Verification' FROM jsonb_array_elements_text(c.incoming_payload->'ministries') e(x)
  ON CONFLICT(member_id,ministry) DO NOTHING;
  PERFORM registry_private.registry_sync_member_mirror_v1(mid);
  next_status:='resolved';
 ELSIF p_decision IN ('approve_identity_change','approve_transfer') THEN
  mid:=target.id;
  INSERT INTO registry_private.identity_write_permits(member_id,actor_id,transaction_id,identity_payload,case_id,case_version,candidate_digest,operation)
  VALUES(mid,a,pg_current_xact_id(),jsonb_build_object(
   -- A registration at the new parish never renames the existing member.
   'first_name',CASE WHEN c.operation='create' THEN target.first_name ELSE c.incoming_payload->>'first_name' END,
   'last_name',CASE WHEN c.operation='create' THEN target.last_name ELSE c.incoming_payload->>'last_name' END,
   'parish',c.incoming_payload->>'parish'),c.id,c.version,registry_private.v2_digest(s),
   CASE WHEN p_decision='approve_transfer' THEN 'transfer' ELSE 'identity_update' END);
  UPDATE public.members m SET first_name=p.identity_payload->>'first_name',last_name=p.identity_payload->>'last_name',
   parish=p.identity_payload->>'parish',updated_at=transaction_timestamp()
  FROM registry_private.identity_write_permits p WHERE p.member_id=m.id AND m.id=mid;
  IF NOT FOUND OR EXISTS(SELECT 1 FROM registry_private.identity_write_permits WHERE member_id=mid)
  THEN RAISE EXCEPTION 'Correction permit not consumed'; END IF;
  IF target.parish IS DISTINCT FROM c.incoming_payload->>'parish' THEN
   INSERT INTO registry_private.v2_parish_history(member_id,kind,from_parish,to_parish,transferred_on,case_id,actor_id)
   VALUES(mid,CASE WHEN p_decision='approve_transfer' THEN 'transfer' ELSE 'correction' END,target.parish,c.incoming_payload->>'parish',moved,c.id,a);
  END IF;
  IF c.operation='create' THEN
   INSERT INTO public.member_ministries(member_id,ministry,status)
   SELECT mid,x,'Pending Verification' FROM jsonb_array_elements_text(c.incoming_payload->'ministries') e(x)
   ON CONFLICT(member_id,ministry) DO NOTHING;
   PERFORM registry_private.registry_sync_member_mirror_v1(mid);
  END IF;
  next_status:='resolved';
 ELSIF p_decision='discard' THEN next_status:='discarded';
 ELSIF p_decision='refer_transfer' THEN next_status:='referred';
 -- Hold returns a case referred by mistake to the queue; a parish change stays referred.
 ELSE next_status:=CASE WHEN c.operation='create' THEN 'pending' ELSE c.status END;
 END IF;
 UPDATE registry_private.identity_review_cases SET status=next_status,version=version+1,result_member_id=mid,
  closed_at=CASE WHEN next_status IN ('resolved','discarded') THEN transaction_timestamp() ELSE NULL END
  WHERE id=c.id RETURNING * INTO c;
 PERFORM registry_private.v2_snapshot(c.id,c.version,s);
 PERFORM registry_private.v2_event(c.id,c.version,a,p_decision,r,mid);
 o:=jsonb_build_object('status',CASE WHEN p_decision='hold' THEN 'held' ELSE next_status END,'case_id',c.id,'version',c.version,'member_id',mid);
 IF mid IS NOT NULL THEN o:=o||jsonb_build_object('uid',(SELECT uid FROM public.members WHERE id=mid)); END IF;
 RETURN registry_private.v2_record(a,p_request_id,d,o);
END $$;

-- Any active Registry administrator can now open a case. They can already read
-- the same member records. Ordinary and finance accounts still cannot.
CREATE OR REPLACE FUNCTION public.registry_get_identity_review_v2(p_case_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path='' AS $$
DECLARE c registry_private.identity_review_cases%ROWTYPE; a uuid;
BEGIN
 a:=registry_private.v2_actor();
 SELECT * INTO c FROM registry_private.identity_review_cases WHERE id=p_case_id;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','not_found'); END IF;
 RETURN jsonb_build_object('case_id',c.id,'status',c.status,'version',c.version,'submitted_by_you',c.submitted_by=a,
 'submitted_at',c.submitted_at,'operation',c.operation,'source',c.source,'target_member_id',c.target_member_id,'subject',c.subject_snapshot,
 'legacy_flag_id',c.legacy_flag_id,'incoming',c.incoming_payload-'notes','candidates',c.candidate_snapshot,
 'related_case_ids',to_jsonb(c.related_case_ids),'result_member_id',c.result_member_id,
 'required_parishes',to_jsonb(registry_private.v2_required_parishes(c,c.candidate_snapshot,c.related_case_ids)),
 'history',(SELECT coalesce(jsonb_agg(jsonb_build_object('action',e.event_type,'at',e.happened_at,'reason',e.reason) ORDER BY e.case_version,e.happened_at),'[]'::jsonb)
  FROM registry_private.identity_review_events e WHERE e.case_id=c.id));
END $$;
CREATE OR REPLACE FUNCTION public.registry_list_identity_reviews_v2(p_limit integer DEFAULT 50,p_after uuid DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path='' AS $$
DECLARE o jsonb;
BEGIN
 PERFORM registry_private.v2_actor();
 IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'Invalid page size' USING ERRCODE='22023'; END IF;
 SELECT coalesce(jsonb_agg(to_jsonb(q) ORDER BY q.case_id),'[]'::jsonb) INTO o
 FROM (SELECT id AS case_id,status,version,submitted_at,incoming_payload->>'first_name' AS first_name,
  incoming_payload->>'last_name' AS last_name,incoming_payload->>'parish' AS parish FROM registry_private.identity_review_cases
 WHERE status IN ('pending','referred') AND (p_after IS NULL OR id>p_after) ORDER BY id LIMIT p_limit) q;
 RETURN o;
END $$;
-- Monthly check: decisions with their investigation record, oldest first.
CREATE FUNCTION public.registry_list_decided_cases_v2(p_month date,p_limit integer DEFAULT 50,p_offset integer DEFAULT 0) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path='' AS $$
DECLARE o jsonb; m date:=date_trunc('month',p_month::timestamp)::date;
BEGIN
 PERFORM registry_private.v2_actor();
 IF p_month IS NULL OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 OR p_offset IS NULL OR p_offset NOT BETWEEN 0 AND 100000
 THEN RAISE EXCEPTION 'Invalid page' USING ERRCODE='22023'; END IF;
 SELECT coalesce(jsonb_agg(to_jsonb(q) ORDER BY q.decided_at,q.case_id),'[]'::jsonb) INTO o FROM (
  SELECT c.id AS case_id,c.closed_at AS decided_at,c.incoming_payload->>'first_name' AS first_name,c.incoming_payload->>'last_name' AS last_name,
   c.incoming_payload->>'parish' AS parish,coalesce(i.decision,CASE WHEN c.status='discarded' THEN 'discard' ELSE 'reviewed' END) AS decision,
   i.decided_own_submission,h.from_parish,h.to_parish,h.transferred_on,i.parish_contacts,i.identity_proof,i.priest_name,i.priest_recommended_on,i.approval_reference,i.approved_on,
   (SELECT e.reason FROM registry_private.identity_review_events e WHERE e.case_id=c.id AND e.case_version=c.version ORDER BY e.happened_at DESC LIMIT 1) AS reason,
   (SELECT uid FROM public.members WHERE id=c.result_member_id) AS uid
  FROM registry_private.identity_review_cases c LEFT JOIN registry_private.v2_case_investigations i ON i.case_id=c.id AND i.case_version=c.version-1
  LEFT JOIN registry_private.v2_parish_history h ON h.case_id=c.id
  WHERE c.status IN ('resolved','discarded') AND (c.closed_at AT TIME ZONE 'Asia/Manila')::date>=m
   AND (c.closed_at AT TIME ZONE 'Asia/Manila')::date<(m+interval '1 month')::date
  ORDER BY c.closed_at,c.id LIMIT p_limit OFFSET p_offset) q;
 RETURN o;
END $$;
CREATE FUNCTION public.registry_get_parish_history_v2(p_member_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path='' AS $$
DECLARE o jsonb;
BEGIN
 PERFORM registry_private.v2_actor();
 SELECT coalesce(jsonb_agg(jsonb_build_object('kind',h.kind,'from_parish',h.from_parish,'to_parish',h.to_parish,
  'transferred_on',h.transferred_on,'recorded_at',h.recorded_at,'approval_reference',i.approval_reference,'approved_on',i.approved_on) ORDER BY h.id),'[]'::jsonb) INTO o
 FROM registry_private.v2_parish_history h JOIN registry_private.v2_case_investigations i ON i.case_id=h.case_id
 WHERE h.member_id=p_member_id;
 RETURN o;
END $$;
REVOKE ALL ON FUNCTION public.registry_decide_identity_case_v2(uuid,uuid,integer,text,uuid,text,jsonb),
 public.registry_list_decided_cases_v2(date,integer,integer),public.registry_get_parish_history_v2(uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.registry_decide_identity_case_v2(uuid,uuid,integer,text,uuid,text,jsonb),
 public.registry_list_decided_cases_v2(date,integer,integer),public.registry_get_parish_history_v2(uuid) TO authenticated;

-- One approved backup administrator, appointed and ended only by the database
-- owner. History is append-only; the latest row is the current state.
CREATE TABLE registry_private.v2_backup_administrator_history(
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
 action text NOT NULL CHECK(action IN ('appointed','ended')),
 authorization_reference text NOT NULL CHECK(length(authorization_reference) BETWEEN 12 AND 500),
 recorded_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
ALTER TABLE registry_private.v2_backup_administrator_history ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON registry_private.v2_backup_administrator_history FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER v2_backup_history_immutable BEFORE UPDATE OR DELETE ON registry_private.v2_backup_administrator_history
 FOR EACH ROW EXECUTE FUNCTION registry_private.v2_forbid_destructive();
CREATE TRIGGER v2_backup_history_no_truncate BEFORE TRUNCATE ON registry_private.v2_backup_administrator_history
 FOR EACH STATEMENT EXECUTE FUNCTION registry_private.v2_forbid_destructive();
CREATE FUNCTION registry_private.v2_current_backup() RETURNS uuid
LANGUAGE sql STABLE SET search_path='' AS $$
 SELECT CASE WHEN h.action='appointed' THEN h.user_id END FROM registry_private.v2_backup_administrator_history h ORDER BY h.id DESC LIMIT 1
$$;
-- The approved administrator must be active; nobody else may be, except the backup.
CREATE FUNCTION registry_private.v2_registry_grants_match(p_registry uuid) RETURNS boolean
LANGUAGE sql STABLE SET search_path='' AS $$
 SELECT EXISTS(SELECT 1 FROM registry_private.registration_administrators WHERE user_id=p_registry AND active AND revoked_at IS NULL)
 AND NOT EXISTS(SELECT 1 FROM registry_private.registration_administrators WHERE active AND revoked_at IS NULL
  AND user_id<>p_registry AND user_id IS DISTINCT FROM registry_private.v2_current_backup())
$$;
CREATE FUNCTION registry_private.v2_set_backup_administrator(p_user uuid,p_action text,p_authorization_reference text) RETURNS text
LANGUAGE plpgsql VOLATILE SET search_path='' SET lock_timeout='3s' AS $$
DECLARE a registry_private.v2_launch_staff_appointments%ROWTYPE; r text:=btrim(p_authorization_reference); b uuid;
BEGIN
 IF current_user<>'postgres' OR current_setting('lmr.release_target_fingerprint',true) IS DISTINCT FROM
  (SELECT encode(sha256(convert_to(system_identifier::text||':'||current_database(),'UTF8')),'hex') FROM pg_catalog.pg_control_system())
 THEN RAISE EXCEPTION 'Owner and correct target required' USING ERRCODE='42501'; END IF;
 IF p_user IS NULL OR p_action IS NULL OR p_action NOT IN ('appointed','ended') OR r IS NULL OR length(r) NOT BETWEEN 12 AND 500
 THEN RAISE EXCEPTION 'Backup account and approval reference required' USING ERRCODE='22023'; END IF;
 LOCK TABLE registry_private.v2_launch_staff_appointments,registry_private.registration_administrators,
  registry_private.v2_backup_administrator_history IN SHARE ROW EXCLUSIVE MODE;
 SELECT * INTO a FROM registry_private.v2_launch_staff_appointments WHERE singleton;
 IF NOT FOUND THEN RAISE EXCEPTION 'Approved accounts must be bound first' USING ERRCODE='42501'; END IF;
 b:=registry_private.v2_current_backup();
 IF p_action='appointed' THEN
  IF b IS NOT NULL THEN RAISE EXCEPTION 'End the current backup appointment first' USING ERRCODE='42501'; END IF;
  IF p_user IN(a.registry_actor,a.cowl_actor,a.curia_actor) OR NOT EXISTS(SELECT 1 FROM auth.users u WHERE u.id=p_user
   AND nullif(btrim(u.email),'') IS NOT NULL AND u.email_confirmed_at IS NOT NULL AND NOT coalesce(u.is_anonymous,false)
   AND (u.banned_until IS NULL OR u.banned_until<=now()))
  THEN RAISE EXCEPTION 'Backup must be a separate, confirmed account' USING ERRCODE='42501'; END IF;
  INSERT INTO registry_private.registration_administrators(user_id,active) VALUES(p_user,true)
  ON CONFLICT(user_id) DO UPDATE SET active=true,revoked_at=NULL;
 ELSE
  IF b IS DISTINCT FROM p_user THEN RAISE EXCEPTION 'Account is not the current backup' USING ERRCODE='42501'; END IF;
  UPDATE registry_private.registration_administrators SET active=false,revoked_at=transaction_timestamp() WHERE user_id=p_user;
 END IF;
 INSERT INTO registry_private.v2_backup_administrator_history(user_id,action,authorization_reference) VALUES(p_user,p_action,r);
 RETURN p_action;
END $$;
CREATE OR REPLACE FUNCTION registry_private.v2_launch_binding_preflight(
 p_registry uuid,p_cowl uuid,p_curia uuid
) RETURNS jsonb LANGUAGE sql STABLE SET search_path='' AS $$
 SELECT jsonb_build_object(
  'distinct_accounts',p_registry IS NOT NULL AND p_cowl IS NOT NULL AND p_curia IS NOT NULL AND p_registry<>p_curia AND p_registry<>p_cowl AND p_cowl<>p_curia,
  'accounts_eligible',(SELECT count(*)=3 FROM auth.users u WHERE u.id IN(p_registry,p_cowl,p_curia)
   AND u.email IS NOT NULL AND btrim(u.email)<>'' AND u.email_confirmed_at IS NOT NULL
   AND NOT coalesce(u.is_anonymous,false) AND (u.banned_until IS NULL OR u.banned_until<=now())),
  'registry_grants_match',registry_private.v2_registry_grants_match(p_registry),
  'finance_grants_match',(SELECT count(*)=2 FROM public.fs_staff_grants WHERE revoked_at IS NULL)
   AND EXISTS(SELECT 1 FROM public.fs_staff_grants WHERE user_id=p_cowl AND role_code='cowl_financial_workspace_viewer'
     AND revoked_at IS NULL AND granted_at<=now() AND (expires_at IS NULL OR expires_at>now()))
   AND EXISTS(SELECT 1 FROM public.fs_staff_grants WHERE user_id=p_curia AND role_code='curia_financial_workspace_viewer'
     AND revoked_at IS NULL AND granted_at<=now() AND (expires_at IS NULL OR expires_at>now())),
  'independent_roles_unassigned',NOT EXISTS(SELECT 1 FROM registry_private.identity_reviewer_grants WHERE active AND revoked_at IS NULL)
   AND NOT EXISTS(SELECT 1 FROM registry_private.v2_evidence_custodian_grants WHERE active AND revoked_at IS NULL)
   AND NOT EXISTS(SELECT 1 FROM registry_private.v2_legacy_supervisor_grants WHERE active AND revoked_at IS NULL)
   AND NOT EXISTS(SELECT 1 FROM registry_private.v2_batch_supervisor_grants WHERE active AND revoked_at IS NULL),
  'binding_compatible',NOT EXISTS(SELECT 1 FROM registry_private.v2_launch_staff_appointments a
    WHERE a.registry_actor IS DISTINCT FROM p_registry OR a.cowl_actor IS DISTINCT FROM p_cowl OR a.curia_actor IS DISTINCT FROM p_curia)
 );
$$;
CREATE OR REPLACE FUNCTION public.staff_access_launch_roster_v1() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE actor uuid:=auth.uid(); a registry_private.v2_launch_staff_appointments%ROWTYPE; o jsonb;
BEGIN
 SELECT * INTO a FROM registry_private.v2_launch_staff_appointments WHERE singleton;
 IF NOT FOUND OR actor IS NULL OR actor<>a.registry_actor OR NOT EXISTS(
   SELECT 1 FROM registry_private.registration_administrators WHERE user_id=actor AND active AND revoked_at IS NULL)
 THEN RAISE EXCEPTION 'Approved Registry administrator required' USING ERRCODE='42501'; END IF;
 IF (SELECT count(*) FROM auth.users u WHERE u.id IN(a.registry_actor,a.cowl_actor,a.curia_actor) AND u.email IS NOT NULL AND btrim(u.email)<>'' AND u.email_confirmed_at IS NOT NULL AND NOT coalesce(u.is_anonymous,false) AND (u.banned_until IS NULL OR u.banned_until<=now()))<>3
 OR NOT registry_private.v2_registry_grants_match(a.registry_actor)
 OR (SELECT count(*) FROM public.fs_staff_grants WHERE revoked_at IS NULL)<>2
 OR NOT EXISTS(SELECT 1 FROM public.fs_staff_grants WHERE user_id=a.cowl_actor AND role_code='cowl_financial_workspace_viewer' AND revoked_at IS NULL AND granted_at<=now() AND (expires_at IS NULL OR expires_at>now()))
 OR NOT EXISTS(SELECT 1 FROM public.fs_staff_grants WHERE user_id=a.curia_actor AND role_code='curia_financial_workspace_viewer' AND revoked_at IS NULL AND granted_at<=now() AND (expires_at IS NULL OR expires_at>now()))
 OR EXISTS(SELECT 1 FROM registry_private.identity_reviewer_grants WHERE active AND revoked_at IS NULL)
 OR EXISTS(SELECT 1 FROM registry_private.v2_evidence_custodian_grants WHERE active AND revoked_at IS NULL)
 OR EXISTS(SELECT 1 FROM registry_private.v2_legacy_supervisor_grants WHERE active AND revoked_at IS NULL)
 OR EXISTS(SELECT 1 FROM registry_private.v2_batch_supervisor_grants WHERE active AND revoked_at IS NULL)
 THEN RAISE EXCEPTION 'Launch appointment and active grant mismatch' USING ERRCODE='42501'; END IF;
 WITH roles AS (
 SELECT actor AS user_id,'registry_administrator'::text AS role_code
 UNION ALL SELECT a.cowl_actor,'cowl_financial_workspace_viewer'
 UNION ALL SELECT a.curia_actor,'curia_financial_workspace_viewer'
 ), roster AS (
 SELECT u.id,u.email,jsonb_agg(jsonb_build_object('roleCode',r.role_code,'active',true) ORDER BY r.role_code) AS roles
 FROM roles r JOIN auth.users u ON u.id=r.user_id GROUP BY u.id,u.email
 )
 SELECT jsonb_build_object('currentUserId',actor,'mutationsEnabled',false,
 'users',coalesce(jsonb_agg(to_jsonb(roster) ORDER BY id),'[]'::jsonb)) INTO o FROM roster;
 RETURN o;
END $$;
REVOKE ALL ON FUNCTION registry_private.v2_required_parishes(registry_private.identity_review_cases,jsonb,uuid[]),
 registry_private.v2_investigation_date(jsonb,text),registry_private.v2_check_investigation(registry_private.identity_review_cases,jsonb,uuid[],jsonb),
 registry_private.v2_decision_allowed(registry_private.identity_review_cases,uuid,text),registry_private.v2_current_backup(),
 registry_private.v2_registry_grants_match(uuid),registry_private.v2_set_backup_administrator(uuid,text,text)
 FROM PUBLIC,anon,authenticated,service_role;
COMMIT;
