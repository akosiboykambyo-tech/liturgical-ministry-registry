-- REVIEW ONLY / DISPOSABLE POSTGRESQL TRIAL. NOT A MIGRATION.
-- Never execute on existing TEST or Production. Requires empty catalog-derived
-- fixture in dedicated lmr_v2_disposable database and explicit fixture marker.
-- Slice 1: individual registration and create-case resolution only.
BEGIN;
DO $preflight$
BEGIN
 IF current_database() <> 'lmr_v2_disposable'
    OR to_regclass('registry_private.v2_disposable_fixture') IS NULL
 THEN RAISE EXCEPTION 'Disposable QA fixture required'; END IF;
 IF NOT EXISTS (SELECT 1 FROM registry_private.v2_disposable_fixture WHERE marker='synthetic-rc1-v2')
    OR EXISTS (SELECT 1 FROM public.members)
    OR EXISTS (SELECT 1 FROM public.duplicate_flags)
    OR to_regclass('public.unique_member_registry_idx') IS NULL
    OR to_regclass('public.uq_members_name_parish_ministries') IS NULL
    OR to_regprocedure('public.registry_admin_member_write_v1(text,jsonb)') IS NULL
    OR to_regprocedure('registry_private.registry_sync_member_mirror_v1(uuid)') IS NULL
 THEN RAISE EXCEPTION 'Unexpected fixture state; stop'; END IF;
END
$preflight$;
CREATE COLLATION registry_private.v2_root (provider=icu, locale='und', deterministic=true);

CREATE TABLE registry_private.identity_reviewer_grants (
 user_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE RESTRICT,
 granted_at timestamptz NOT NULL DEFAULT transaction_timestamp(),
 granted_by uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
 active boolean NOT NULL DEFAULT true,
 revoked_at timestamptz,
 revoked_by uuid REFERENCES auth.users(id) ON DELETE RESTRICT,
 CHECK ((active AND revoked_at IS NULL AND revoked_by IS NULL)
     OR (NOT active AND revoked_at IS NOT NULL AND revoked_by IS NOT NULL)),
 CHECK (user_id <> granted_by)
);
CREATE TABLE registry_private.identity_review_cases (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 operation text NOT NULL DEFAULT 'create' CHECK (operation='create'),
 source text NOT NULL DEFAULT 'individual' CHECK (source='individual'),
 submitted_by uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
 submitted_at timestamptz NOT NULL DEFAULT transaction_timestamp(),
 status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','referred','resolved','discarded')),
 version integer NOT NULL DEFAULT 1 CHECK (version>0),
 policy_version text NOT NULL DEFAULT 'names-nfc-levenshtein-v1',
 incoming_payload jsonb NOT NULL,
 payload_digest text NOT NULL,
 candidate_snapshot jsonb NOT NULL,
 related_case_ids uuid[] NOT NULL DEFAULT '{}',
 result_member_id uuid REFERENCES public.members(id) ON DELETE RESTRICT,
 closed_at timestamptz,
 CHECK ((status IN ('resolved','discarded')) = (closed_at IS NOT NULL)),
 CHECK ((status='resolved') = (result_member_id IS NOT NULL))
);
CREATE TABLE registry_private.identity_review_candidates (
 case_id uuid NOT NULL REFERENCES registry_private.identity_review_cases(id) ON DELETE RESTRICT,
 case_version integer NOT NULL CHECK(case_version>0),
 member_id uuid NOT NULL REFERENCES public.members(id) ON DELETE RESTRICT,
 match_kind text NOT NULL CHECK(match_kind IN ('exact','cross_parish','similar')),
 identity_snapshot jsonb NOT NULL,
 PRIMARY KEY(case_id,case_version,member_id)
);
CREATE TABLE registry_private.identity_review_events (
 event_id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 case_id uuid NOT NULL REFERENCES registry_private.identity_review_cases(id) ON DELETE RESTRICT,
 case_version integer NOT NULL CHECK(case_version>0),
 actor_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
 event_type text NOT NULL CHECK(event_type IN ('submitted','refreshed','same_person','different_person','discard','hold','refer_transfer')),
 reason text CHECK(length(reason)<=500),
 happened_at timestamptz NOT NULL DEFAULT transaction_timestamp(),
 result_member_id uuid REFERENCES public.members(id) ON DELETE RESTRICT
);
CREATE TABLE registry_private.registration_requests (
 actor_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
 request_id uuid NOT NULL,
 payload_digest text NOT NULL,
 outcome jsonb NOT NULL,
 created_at timestamptz NOT NULL DEFAULT transaction_timestamp(),
 PRIMARY KEY(actor_id,request_id)
);
CREATE TABLE registry_private.identity_write_permits (
 member_id uuid PRIMARY KEY,
 actor_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
 transaction_id xid8 NOT NULL,
 identity_payload jsonb NOT NULL,
 case_id uuid REFERENCES registry_private.identity_review_cases(id) ON DELETE RESTRICT,
 case_version integer,
 candidate_digest text,
 CHECK ((case_id IS NULL AND case_version IS NULL AND candidate_digest IS NULL)
 OR (case_id IS NOT NULL AND case_version IS NOT NULL AND candidate_digest IS NOT NULL))
);
CREATE INDEX v2_review_status_idx ON registry_private.identity_review_cases(status,submitted_at,id);
CREATE INDEX v2_candidate_member_idx ON registry_private.identity_review_candidates(member_id);
CREATE INDEX v2_event_case_idx ON registry_private.identity_review_events(case_id,happened_at);
ALTER TABLE registry_private.identity_reviewer_grants ENABLE ROW LEVEL SECURITY;
ALTER TABLE registry_private.identity_review_cases ENABLE ROW LEVEL SECURITY;
ALTER TABLE registry_private.identity_review_candidates ENABLE ROW LEVEL SECURITY;
ALTER TABLE registry_private.identity_review_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE registry_private.registration_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE registry_private.identity_write_permits ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON SCHEMA registry_private FROM PUBLIC,anon,authenticated;
REVOKE ALL ON registry_private.identity_reviewer_grants,registry_private.identity_review_cases,
 registry_private.identity_review_candidates,registry_private.identity_review_events,
 registry_private.registration_requests,registry_private.identity_write_permits FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION registry_private.v2_name_normalize(p_name text)
RETURNS text LANGUAGE sql IMMUTABLE STRICT
SET search_path TO ''
AS $guard$
  SELECT pg_catalog.lower(pg_catalog.btrim(
    pg_catalog.regexp_replace(pg_catalog.normalize(p_name,'NFC') COLLATE registry_private.v2_root, '[[:space:]]+', ' ', 'g')
  ))
$guard$;

CREATE OR REPLACE FUNCTION registry_private.v2_name_edit_distance(p_a text,p_b text)
RETURNS integer LANGUAGE plpgsql IMMUTABLE STRICT
SET search_path TO ''
AS $guard$
DECLARE
  a text := p_a; b text := p_b;
  i integer; j integer; cost integer;
  previous integer[]; current integer[];
BEGIN
  IF a=b THEN RETURN 0; END IF;
  SELECT pg_catalog.array_agg(g ORDER BY g) INTO previous
  FROM pg_catalog.generate_series(0,pg_catalog.char_length(b)) AS g;
  FOR i IN 1..pg_catalog.char_length(a) LOOP
    current := ARRAY[i];
    FOR j IN 1..pg_catalog.char_length(b) LOOP
      cost := CASE WHEN pg_catalog.substr(a,i,1)=pg_catalog.substr(b,j,1) THEN 0 ELSE 1 END;
      current := pg_catalog.array_append(current, least(
        previous[j+1]+1,
        current[j]+1,
        previous[j]+cost
      ));
    END LOOP;
    previous := current;
  END LOOP;
  RETURN previous[pg_catalog.char_length(b)+1];
END
$guard$;

CREATE OR REPLACE FUNCTION registry_private.v2_names_similar(p_a text,p_b text)
RETURNS boolean LANGUAGE plpgsql IMMUTABLE STRICT
SET search_path TO ''
AS $guard$
DECLARE
  a text := registry_private.v2_name_normalize(p_a);
  b text := registry_private.v2_name_normalize(p_b);
  digits_a text[];
  digits_b text[];
  longest integer;
BEGIN
  IF a=b THEN RETURN true; END IF;
  SELECT COALESCE(pg_catalog.array_agg(m[1] ORDER BY n),ARRAY[]::text[])
  INTO digits_a FROM pg_catalog.regexp_matches(a,'[[:digit:]]+','g')
  WITH ORDINALITY AS v(m,n);
  SELECT COALESCE(pg_catalog.array_agg(m[1] ORDER BY n),ARRAY[]::text[])
  INTO digits_b FROM pg_catalog.regexp_matches(b,'[[:digit:]]+','g')
  WITH ORDINALITY AS v(m,n);
  IF digits_a IS DISTINCT FROM digits_b THEN RETURN false; END IF;
  IF pg_catalog.char_length(a)<=3 OR pg_catalog.char_length(b)<=3 THEN RETURN false; END IF;
  longest := greatest(pg_catalog.char_length(a),pg_catalog.char_length(b));
  IF pg_catalog.abs(pg_catalog.char_length(a)-pg_catalog.char_length(b))::numeric / longest > 0.2
  THEN RETURN false; END IF;
  RETURN 1 - registry_private.v2_name_edit_distance(a,b)::numeric/longest >= 0.8;
END
$guard$;


CREATE FUNCTION registry_private.v2_digest(p_value jsonb) RETURNS text
LANGUAGE sql IMMUTABLE STRICT SET search_path='' AS $$
 SELECT pg_catalog.encode(pg_catalog.sha256(pg_catalog.convert_to(p_value::text,'UTF8')),'hex')
$$;

CREATE FUNCTION registry_private.v2_actor(p_reviewer boolean DEFAULT false) RETURNS uuid
LANGUAGE plpgsql VOLATILE SET search_path='' AS $$
DECLARE a uuid:=auth.uid();
BEGIN
 IF a IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
 PERFORM 1 FROM registry_private.registration_administrators
 WHERE user_id=a AND active AND revoked_at IS NULL FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Registry access required' USING ERRCODE='42501'; END IF;
 IF p_reviewer THEN
   PERFORM 1 FROM registry_private.identity_reviewer_grants
    WHERE user_id=a AND active AND revoked_at IS NULL FOR SHARE;
   IF NOT FOUND THEN RAISE EXCEPTION 'Reviewer access required' USING ERRCODE='42501'; END IF;
 END IF;
 RETURN a;
END $$;

CREATE FUNCTION registry_private.v2_lock() RETURNS void
LANGUAGE plpgsql VOLATILE SET search_path='' AS $$
BEGIN
 IF current_setting('transaction_isolation') <> 'read committed'
 THEN RAISE EXCEPTION 'Unsupported isolation level' USING ERRCODE='25001'; END IF;
 PERFORM pg_catalog.pg_advisory_xact_lock(7340385920261201::bigint);
END $$;

CREATE FUNCTION registry_private.v2_validate(p jsonb) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path='' AS $$
DECLARE f text; l text; parish text; y integer; ms text[]; n text;
BEGIN
 IF p IS NULL OR jsonb_typeof(p) IS DISTINCT FROM 'object' THEN
  RAISE EXCEPTION 'Invalid registration payload' USING ERRCODE='22023'; END IF;
 IF EXISTS(SELECT 1 FROM jsonb_object_keys(p) k(key) WHERE key NOT IN
 ('first_name','last_name','parish','service_year','ministries','notes'))
 OR jsonb_typeof(p->'first_name') IS DISTINCT FROM 'string'
 OR jsonb_typeof(p->'last_name') IS DISTINCT FROM 'string'
 OR jsonb_typeof(p->'parish') IS DISTINCT FROM 'string'
 OR jsonb_typeof(p->'service_year') IS DISTINCT FROM 'number'
 OR coalesce(p->>'service_year','') !~ '^[0-9]{4}$'
 OR jsonb_typeof(p->'ministries') IS DISTINCT FROM 'array'
 OR (p ? 'notes' AND jsonb_typeof(p->'notes') NOT IN ('string','null'))
 THEN RAISE EXCEPTION 'Invalid registration fields' USING ERRCODE='22023'; END IF;
 f:=btrim(p->>'first_name'); l:=btrim(p->>'last_name'); parish:=btrim(p->>'parish');
 y:=(p->>'service_year')::integer; n:=nullif(btrim(p->>'notes'),'');
 IF registry_private.v2_name_normalize(f)='' OR registry_private.v2_name_normalize(l)=''
 OR registry_private.v2_name_normalize(parish)='' OR length(f)>100 OR length(l)>100
 OR length(parish)>200 OR y NOT BETWEEN 1900 AND 2100 OR length(coalesce(n,''))>4000
 OR jsonb_array_length(p->'ministries') NOT BETWEEN 1 AND 6
 THEN RAISE EXCEPTION 'Invalid registration values' USING ERRCODE='22023'; END IF;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(p->'ministries') AS x(v)
  WHERE jsonb_typeof(v)<>'string' OR (v#>>'{}') NOT IN (
  'Mother Butler Guild','Ministry of Greeters and Collectors','Extraordinary Ministers of Holy Communion',
  'Ministry of Lectors and Commentators','Ministry of Liturgical Music','Ministry of Altar Servers'))
 THEN RAISE EXCEPTION 'Invalid ministry' USING ERRCODE='22023'; END IF;
 SELECT array_agg(DISTINCT v ORDER BY v) INTO ms FROM jsonb_array_elements_text(p->'ministries') x(v);
 RETURN jsonb_build_object('first_name',f,'last_name',l,'parish',parish,'service_year',y,'ministries',to_jsonb(ms),'notes',n);
END $$;

-- Full recall first; benchmark before any index/filter optimization.
CREATE FUNCTION registry_private.v2_candidates(p jsonb) RETURNS jsonb
LANGUAGE sql VOLATILE SET search_path='' AS $$
 SELECT coalesce(jsonb_agg(jsonb_build_object('member_id',m.id,'uid',m.uid,
 'first_name',m.first_name,'last_name',m.last_name,'parish',m.parish,
 'match_kind',CASE WHEN registry_private.v2_name_normalize(m.first_name)=registry_private.v2_name_normalize(p->>'first_name')
 AND registry_private.v2_name_normalize(m.last_name)=registry_private.v2_name_normalize(p->>'last_name')
 THEN CASE WHEN registry_private.v2_name_normalize(m.parish)=registry_private.v2_name_normalize(p->>'parish')
 THEN 'exact' ELSE 'cross_parish' END ELSE 'similar' END) ORDER BY m.id),'[]'::jsonb)
 FROM public.members m
 WHERE registry_private.v2_names_similar(m.first_name,p->>'first_name')
 AND registry_private.v2_names_similar(m.last_name,p->>'last_name')
$$;
CREATE FUNCTION registry_private.v2_related(p jsonb, excluded uuid) RETURNS uuid[]
LANGUAGE sql VOLATILE SET search_path='' AS $$
 SELECT coalesce(array_agg(c.id ORDER BY c.id),'{}'::uuid[])
 FROM registry_private.identity_review_cases c WHERE c.id IS DISTINCT FROM excluded
 AND c.status IN ('pending','referred')
 AND registry_private.v2_names_similar(c.incoming_payload->>'first_name',p->>'first_name')
 AND registry_private.v2_names_similar(c.incoming_payload->>'last_name',p->>'last_name')
$$;
CREATE FUNCTION registry_private.v2_snapshot(c uuid,v integer,s jsonb) RETURNS void
LANGUAGE sql VOLATILE SET search_path='' AS $$
 INSERT INTO registry_private.identity_review_candidates(case_id,case_version,member_id,match_kind,identity_snapshot)
 SELECT c,v,(x->>'member_id')::uuid,x->>'match_kind',x FROM jsonb_array_elements(s) e(x)
$$;
CREATE FUNCTION registry_private.v2_event(c uuid,v integer,a uuid,t text,r text,m uuid) RETURNS void
LANGUAGE sql VOLATILE SET search_path='' AS $$
 INSERT INTO registry_private.identity_review_events(case_id,case_version,actor_id,event_type,reason,result_member_id)
 VALUES(c,v,a,t,r,m)
$$;
CREATE FUNCTION registry_private.v2_event_immutable() RETURNS trigger LANGUAGE plpgsql SET search_path='' AS $$
BEGIN RAISE EXCEPTION 'Review history is append-only' USING ERRCODE='42501'; END $$;
CREATE TRIGGER v2_event_immutable BEFORE UPDATE OR DELETE ON registry_private.identity_review_events
FOR EACH ROW EXECUTE FUNCTION registry_private.v2_event_immutable();

CREATE FUNCTION registry_private.v2_replay(a uuid,k uuid,d text) RETURNS jsonb
LANGUAGE plpgsql VOLATILE SET search_path='' AS $$
DECLARE q registry_private.registration_requests%ROWTYPE;
BEGIN
 IF k IS NULL THEN RAISE EXCEPTION 'Request ID required' USING ERRCODE='22023'; END IF;
 SELECT * INTO q FROM registry_private.registration_requests WHERE actor_id=a AND request_id=k;
 IF NOT FOUND THEN RETURN NULL; END IF;
 IF q.payload_digest<>d THEN RAISE EXCEPTION 'Request key already used for a different payload' USING ERRCODE='22023'; END IF;
 RETURN q.outcome;
END $$;
CREATE FUNCTION registry_private.v2_record(a uuid,k uuid,d text,o jsonb) RETURNS jsonb
LANGUAGE plpgsql VOLATILE SET search_path='' AS $$
BEGIN
 INSERT INTO registry_private.registration_requests(actor_id,request_id,payload_digest,outcome) VALUES(a,k,d,o);
 RETURN o;
END $$;

-- Private single-use authorization, tied to current transaction and actor.
-- No client-supplied GUC, token, flag or permission parameter.
CREATE FUNCTION registry_private.v2_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path='' AS $$
DECLARE p registry_private.identity_write_permits%ROWTYPE;
BEGIN
 IF TG_OP='UPDATE' THEN
   IF NEW.id IS DISTINCT FROM OLD.id OR NEW.uid IS DISTINCT FROM OLD.uid THEN
     RAISE EXCEPTION 'Registry identity identifiers are immutable' USING ERRCODE='42501'; END IF;
   IF ROW(NEW.first_name,NEW.last_name,NEW.parish) IS NOT DISTINCT FROM ROW(OLD.first_name,OLD.last_name,OLD.parish)
   THEN RETURN NEW; END IF;
   RAISE EXCEPTION 'Identity correction requires v2 workflow (not yet implemented)' USING ERRCODE='42501';
 END IF;
 DELETE FROM registry_private.identity_write_permits
 WHERE member_id=NEW.id AND actor_id=auth.uid() AND transaction_id=pg_current_xact_id()
 AND identity_payload=jsonb_build_object('first_name',NEW.first_name,'last_name',NEW.last_name,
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
CREATE TRIGGER zz_v2_identity_guard BEFORE INSERT OR UPDATE ON public.members
 FOR EACH ROW EXECUTE FUNCTION registry_private.v2_guard();

-- Trial index replacement ONLY inside explicitly empty disposable fixture.
-- Existing UID/PK and member-ministry uniqueness preserved. Never use as
-- production DDL. Real migration and rollback after legitimate collisions pending.
DROP INDEX public.unique_member_registry_idx;
DROP INDEX public.uq_members_name_parish_ministries;
CREATE INDEX v2_members_exact_names_idx ON public.members
 (registry_private.v2_name_normalize(first_name),registry_private.v2_name_normalize(last_name));

CREATE FUNCTION registry_private.v2_create(a uuid,p jsonb,c uuid,v integer,s jsonb) RETURNS jsonb
LANGUAGE plpgsql VOLATILE SET search_path='' AS $$
DECLARE m public.members%ROWTYPE; mid uuid:=gen_random_uuid(); ms text[];
BEGIN
 SELECT array_agg(x ORDER BY x) INTO ms FROM jsonb_array_elements_text(p->'ministries') e(x);
 INSERT INTO registry_private.identity_write_permits(member_id,actor_id,transaction_id,identity_payload,case_id,case_version,candidate_digest)
 VALUES(mid,a,pg_current_xact_id(),p,c,v,CASE WHEN c IS NULL THEN NULL ELSE registry_private.v2_digest(s) END);
 INSERT INTO public.members(id,uid,first_name,last_name,parish,ministries,status,service_year,notes)
 VALUES(mid,'PENDING',p->>'first_name',p->>'last_name',p->>'parish',ms,'Pending Verification',(p->>'service_year')::integer,p->>'notes')
 RETURNING * INTO m;
 INSERT INTO public.member_ministries(member_id,ministry,status)
 SELECT mid,x,'Pending Verification' FROM unnest(ms) e(x);
 IF EXISTS(SELECT 1 FROM registry_private.identity_write_permits WHERE member_id=mid)
 THEN RAISE EXCEPTION 'Permit was not consumed'; END IF;
 RETURN jsonb_build_object('status','created','member_id',m.id,'uid',m.uid);
END $$;

CREATE FUNCTION public.registry_submit_registration_v2(p_request_id uuid,p_data jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path='' AS $$
DECLARE a uuid; p jsonb; d text; o jsonb; s jsonb; related uuid[]; c uuid;
BEGIN
 a:=registry_private.v2_actor(); PERFORM registry_private.v2_lock();
 p:=registry_private.v2_validate(p_data);
 d:=registry_private.v2_digest(jsonb_build_object('op','create','payload',p));
 o:=registry_private.v2_replay(a,p_request_id,d); IF o IS NOT NULL THEN RETURN o; END IF;
 s:=registry_private.v2_candidates(p); related:=registry_private.v2_related(p,NULL);
 IF jsonb_array_length(s)=0 AND cardinality(related)=0 THEN
  o:=registry_private.v2_create(a,p,NULL,NULL,NULL);
 ELSE
  INSERT INTO registry_private.identity_review_cases(submitted_by,incoming_payload,payload_digest,candidate_snapshot,related_case_ids)
  VALUES(a,p,registry_private.v2_digest(p),s,related) RETURNING id INTO c;
  PERFORM registry_private.v2_snapshot(c,1,s);
  PERFORM registry_private.v2_event(c,1,a,'submitted',NULL,NULL);
  o:=jsonb_build_object('status','review_required','case_id',c,'version',1);
 END IF;
 RETURN registry_private.v2_record(a,p_request_id,d,o);
END $$;

CREATE FUNCTION public.registry_get_registration_outcome_v2(p_request_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path='' AS $$
DECLARE a uuid; o jsonb;
BEGIN
 a:=registry_private.v2_actor();
 SELECT outcome INTO o FROM registry_private.registration_requests WHERE actor_id=a AND request_id=p_request_id;
 RETURN coalesce(o,jsonb_build_object('status','not_found'));
END $$;
CREATE FUNCTION public.registry_get_identity_review_v2(p_case_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path='' AS $$
DECLARE c registry_private.identity_review_cases%ROWTYPE;
BEGIN
 PERFORM registry_private.v2_actor();
 SELECT * INTO c FROM registry_private.identity_review_cases WHERE id=p_case_id;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','not_found'); END IF;
 RETURN jsonb_build_object('case_id',c.id,'status',c.status,'version',c.version,'submitted_by',c.submitted_by,
 'submitted_at',c.submitted_at,'incoming',c.incoming_payload,'candidates',c.candidate_snapshot,
 'related_case_ids',to_jsonb(c.related_case_ids),'result_member_id',c.result_member_id);
END $$;
CREATE FUNCTION public.registry_list_identity_reviews_v2(p_limit integer DEFAULT 50,p_after uuid DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path='' AS $$
DECLARE o jsonb;
BEGIN
 PERFORM registry_private.v2_actor();
 IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'Invalid page size' USING ERRCODE='22023'; END IF;
 SELECT coalesce(jsonb_agg(to_jsonb(q) ORDER BY q.case_id),'[]'::jsonb) INTO o
 FROM (SELECT id AS case_id,status,version,submitted_at FROM registry_private.identity_review_cases
 WHERE status IN ('pending','referred') AND (p_after IS NULL OR id>p_after) ORDER BY id LIMIT p_limit) q;
 RETURN o;
END $$;

CREATE FUNCTION public.registry_resolve_identity_review_v2(p_request_id uuid,p_case_id uuid,p_expected_version integer,
 p_decision text,p_target_candidate_id uuid,p_reason text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path='' AS $$
DECLARE a uuid; c registry_private.identity_review_cases%ROWTYPE; s jsonb; related uuid[]; d text;
 o jsonb; r text; mid uuid; target public.members%ROWTYPE; next_status text;
BEGIN
 a:=registry_private.v2_actor(true); PERFORM registry_private.v2_lock();
 r:=btrim(p_reason);
 IF p_case_id IS NULL OR p_expected_version IS NULL OR p_expected_version<1 OR
 p_decision IS NULL OR p_decision NOT IN ('same_person','different_person','discard','hold','refer_transfer')
 OR r IS NULL OR length(r) NOT BETWEEN 12 AND 500
 OR ((p_decision='same_person') IS DISTINCT FROM (p_target_candidate_id IS NOT NULL))
 THEN RAISE EXCEPTION 'Invalid review decision' USING ERRCODE='22023'; END IF;
 d:=registry_private.v2_digest(jsonb_build_object('op','resolve','case',p_case_id,'version',p_expected_version,
 'decision',p_decision,'target',p_target_candidate_id,'reason',r));
 o:=registry_private.v2_replay(a,p_request_id,d); IF o IS NOT NULL THEN RETURN o; END IF;
 SELECT * INTO c FROM registry_private.identity_review_cases WHERE id=p_case_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Review case unavailable' USING ERRCODE='22023'; END IF;
 IF c.submitted_by=a THEN RAISE EXCEPTION 'Independent reviewer required' USING ERRCODE='42501'; END IF;
 IF c.status NOT IN ('pending','referred') THEN RAISE EXCEPTION 'Case already closed' USING ERRCODE='22023'; END IF;
 IF c.version<>p_expected_version THEN
  RETURN registry_private.v2_record(a,p_request_id,d,jsonb_build_object('status','stale','case_id',c.id,'version',c.version));
 END IF;
 s:=registry_private.v2_candidates(c.incoming_payload); related:=registry_private.v2_related(c.incoming_payload,c.id);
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
 IF p_decision='same_person' THEN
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
 o:=jsonb_build_object('status',CASE WHEN p_decision='hold' THEN 'held' ELSE next_status END,
 'case_id',c.id,'version',c.version,'member_id',mid);
 RETURN registry_private.v2_record(a,p_request_id,d,o);
END $$;

-- Explicit revoke for every new private helper without changing legacy grants.
DO $priv$
DECLARE f record;
BEGIN
 FOR f IN SELECT p.oid::regprocedure AS signature FROM pg_proc p
 JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='registry_private' AND left(p.proname,3)='v2_'
 LOOP EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC,anon,authenticated',f.signature); END LOOP;
END $priv$;
REVOKE ALL ON FUNCTION public.registry_submit_registration_v2(uuid,jsonb),
 public.registry_get_registration_outcome_v2(uuid), public.registry_get_identity_review_v2(uuid),
 public.registry_list_identity_reviews_v2(integer,uuid),
 public.registry_resolve_identity_review_v2(uuid,uuid,integer,text,uuid,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.registry_submit_registration_v2(uuid,jsonb),
 public.registry_get_registration_outcome_v2(uuid), public.registry_get_identity_review_v2(uuid),
 public.registry_list_identity_reviews_v2(integer,uuid),
 public.registry_resolve_identity_review_v2(uuid,uuid,integer,text,uuid,text) TO authenticated;
COMMIT;
