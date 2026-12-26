-- CONSOLIDATED RC1 OPERATIONAL CANDIDATE / REVIEW ONLY / HOLD.
-- Not in automatic migration discovery. Requires independent approval, real
-- production recovery and coordinated write freeze. No automatic activation.
-- Source metadata and target checks are guards, not human authorization.
BEGIN;
SET LOCAL lock_timeout='3s';
SET LOCAL statement_timeout='120s';
SET LOCAL search_path="$user",public,extensions;
DO $target$
DECLARE observed text;
BEGIN
 IF current_user<>'postgres' OR current_setting('server_version_num')<>'170006'
 OR current_setting('transaction_isolation')<>'read committed'
 THEN RAISE EXCEPTION 'Unexpected owner, server version or transaction isolation'; END IF;
 SELECT encode(sha256(convert_to(system_identifier::text||':'||current_database(),'UTF8')),'hex')
 INTO observed FROM pg_catalog.pg_control_system();
 IF current_setting('lmr.release_target_fingerprint',true) IS DISTINCT FROM observed
 THEN RAISE EXCEPTION 'Consolidated migration target mismatch'; END IF;
 IF length(btrim(coalesce(current_setting('lmr.release_review_reference',true),''))) NOT BETWEEN 12 AND 160
 THEN RAISE EXCEPTION 'Consolidated migration missing review reference'; END IF;
END $target$;
-- Existing data writes must be frozen out-of-band. Refuse long lock queues.
LOCK TABLE public.members,public.member_ministries,public.duplicate_flags,
 public.import_batches,public.audit_logs,public.certificate_downloads,
 public.recommendation_renewal_batches,public.recommendation_renewal_memberships,
 public.scanned_duplicates,public.renewal_review_items,public.name_correction_requests,
 public.public_reports,public.system_settings,public.signatories,
 public.fs_staff_grants,registry_private.registration_administrators,storage.objects,storage.buckets
 IN SHARE ROW EXCLUSIVE MODE;
CREATE TEMP TABLE rc1_source_catalog ON COMMIT DROP AS
WITH rels AS (
 SELECT n.nspname AS ns,c.relname AS name,c.oid,c.relkind,c.relrowsecurity,c.relforcerowsecurity,c.relowner,c.relacl
 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
 WHERE (n.nspname IN ('public','registry_private') AND c.relkind IN ('r','p','v','m','S')) OR (n.nspname='storage' AND c.relname IN ('objects','buckets'))
), catalog AS (
 SELECT 'relations' AS section, ns||'.'||name AS name,
 jsonb_build_array(relkind,relrowsecurity,relforcerowsecurity,pg_get_userbyid(relowner),relacl::text) AS value FROM rels
 UNION ALL
 SELECT 'columns',r.ns||'.'||r.name||'.'||a.attname,jsonb_build_array(a.attnum,format_type(a.atttypid,a.atttypmod),a.attnotnull,a.attidentity,a.attgenerated,pg_get_expr(d.adbin,d.adrelid),a.attacl::text)
 FROM rels r JOIN pg_attribute a ON a.attrelid=r.oid LEFT JOIN pg_attrdef d ON d.adrelid=a.attrelid AND d.adnum=a.attnum WHERE a.attnum>0 AND NOT a.attisdropped
 UNION ALL
 SELECT 'constraints',r.ns||'.'||r.name||'.'||c.conname,jsonb_build_array(pg_get_constraintdef(c.oid),c.convalidated)
 FROM rels r JOIN pg_constraint c ON c.conrelid=r.oid
 UNION ALL
 SELECT 'indexes',r.ns||'.'||r.name||'.'||i.relname,jsonb_build_array(pg_get_indexdef(i.oid),x.indisvalid,x.indisready)
 FROM rels r JOIN pg_index x ON x.indrelid=r.oid JOIN pg_class i ON i.oid=x.indexrelid
 UNION ALL
 SELECT 'routines',n.nspname||'.'||p.proname||'('||pg_get_function_identity_arguments(p.oid)||')',jsonb_build_array(pg_get_functiondef(p.oid),pg_get_userbyid(p.proowner),p.prosecdef,p.proacl::text)
 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname IN ('public','registry_private') AND p.prokind='f'
 UNION ALL
 SELECT 'policies',schemaname||'.'||tablename||'.'||policyname,jsonb_build_array(permissive,roles,cmd,qual,with_check)
 FROM pg_policies WHERE schemaname IN ('public','registry_private','storage')
 UNION ALL
 SELECT 'triggers',r.ns||'.'||r.name||'.'||t.tgname,jsonb_build_array(pg_get_triggerdef(t.oid),t.tgenabled)
 FROM rels r JOIN pg_trigger t ON t.tgrelid=r.oid WHERE NOT t.tgisinternal
 UNION ALL
 SELECT 'defaults',pg_get_userbyid(d.defaclrole)||':'||coalesce(n.nspname,'GLOBAL')||':'||d.defaclobjtype::text,jsonb_build_array(d.defaclacl::text)
 FROM pg_default_acl d LEFT JOIN pg_namespace n ON n.oid=d.defaclnamespace WHERE d.defaclnamespace=0 OR n.nspname IN ('public','registry_private','storage')
 UNION ALL
 SELECT 'role_rights',r.ns||'.'||r.name||':'||a.rolname,jsonb_build_array(has_table_privilege(a.oid,r.oid,'SELECT'),has_table_privilege(a.oid,r.oid,'INSERT'),has_table_privilege(a.oid,r.oid,'UPDATE'),has_table_privilege(a.oid,r.oid,'DELETE'),has_table_privilege(a.oid,r.oid,'TRUNCATE'),has_table_privilege(a.oid,r.oid,'TRIGGER'),has_table_privilege(a.oid,r.oid,'REFERENCES'),has_table_privilege(a.oid,r.oid,'MAINTAIN'),has_any_column_privilege(a.oid,r.oid,'INSERT'),has_any_column_privilege(a.oid,r.oid,'UPDATE'))
 FROM rels r CROSS JOIN pg_roles a WHERE r.relkind IN ('r','p','v','m') AND a.rolname IN ('anon','authenticated','service_role')
), digest AS (
 SELECT section,count(*)::int AS objects,encode(sha256(convert_to(jsonb_agg(jsonb_build_array(name,value) ORDER BY name COLLATE "C")::text,'UTF8')),'hex') AS sha256 FROM catalog GROUP BY section
)
SELECT current_setting('server_version_num') AS version, jsonb_agg(to_jsonb(digest) ORDER BY section) AS catalog_fingerprints FROM digest;
DO $production_catalog$
DECLARE actual jsonb;
BEGIN
 SELECT to_jsonb(c) INTO actual FROM pg_temp.rc1_source_catalog c;
 IF actual IS DISTINCT FROM '{"version":"170006","catalog_fingerprints":[{"sha256":"3b04ad559a94e4a76ef6b09d8fac096c602b289531e75e6a8c39d4df19d50902","objects":210,"section":"columns"},{"sha256":"fede4822582e23ac4ee9a9f49a78f7923e38393d18b8b6522655e0d6fccac2a3","objects":77,"section":"constraints"},{"sha256":"4815b470d32427c722cca96b079ad71422dcc72302299a50b116111261f0e6cd","objects":9,"section":"defaults"},{"sha256":"0e311deb89031e9c22445a5df860190d332d279c3683a9f5b7f8d7e3a79c422b","objects":73,"section":"indexes"},{"sha256":"6c3dafffd06bf5b0af2ea7091937c9613ffb8ff86d353e73aa0c10e14265f1f1","objects":30,"section":"policies"},{"sha256":"431b809ff5abaff887e274de42cc35258dd15c61f2be7494db15694e4faef994","objects":22,"section":"relations"},{"sha256":"81122e0b5e3e51e1ef3f6a36752323b11571b41c2e5219303babcc9814bdc5ee","objects":63,"section":"role_rights"},{"sha256":"503be08ca1ddc4bcb4225fead22c245b606770a7ff04db4f0d84c0a671370a4c","objects":29,"section":"routines"},{"sha256":"dd468d2ae683c1ff722411180108e2f314c63ce13dd4f51b7c333709c586c5cf","objects":17,"section":"triggers"}]}'::jsonb
 THEN RAISE EXCEPTION 'Consolidated migration source catalog mismatch; STOP'; END IF;
 IF to_regclass('registry_private.v2_disposable_fixture') IS NOT NULL
 THEN RAISE EXCEPTION 'Production candidate refuses disposable fixture'; END IF;
END $production_catalog$;
SET LOCAL search_path=pg_catalog,public;
-- Native PostgreSQL distance implementation, installed only inside this atomic
-- migration. The existing source preflight still precedes this step.
DO $native_distance$
BEGIN
 IF current_setting('server_encoding')<>'UTF8'
 OR EXISTS(SELECT 1 FROM pg_extension WHERE extname='fuzzystrmatch')
 OR NOT EXISTS(SELECT 1 FROM pg_available_extension_versions WHERE name='fuzzystrmatch' AND version='1.2' AND trusted AND relocatable)
 OR EXISTS(SELECT 1 FROM pg_roles r WHERE r.rolname IN ('anon','authenticated','service_role') AND has_schema_privilege(r.oid,'extensions','CREATE'))
 THEN RAISE EXCEPTION 'Native distance extension prerequisites changed'; END IF;
END $native_distance$;
CREATE EXTENSION fuzzystrmatch WITH SCHEMA extensions VERSION '1.2';
DO $native_dependency$
BEGIN
 IF to_regprocedure('extensions.levenshtein_less_equal(text,text,integer)') IS NULL
 OR NOT EXISTS(SELECT 1 FROM pg_depend d JOIN pg_extension e ON e.oid=d.refobjid
    WHERE d.classid='pg_proc'::regclass AND d.refclassid='pg_extension'::regclass AND d.deptype='e'
    AND d.objid='extensions.levenshtein_less_equal(text,text,integer)'::regprocedure AND e.extname='fuzzystrmatch')
 THEN RAISE EXCEPTION 'Native distance dependency missing'; END IF;
END $native_dependency$;

CREATE TEMP TABLE rc1_preexisting_routines ON COMMIT DROP AS
 SELECT oid FROM pg_proc WHERE pronamespace IN ('public'::regnamespace,'registry_private'::regnamespace);
CREATE TEMP TABLE rc1_preexisting_relations ON COMMIT DROP AS
 SELECT oid FROM pg_class WHERE relnamespace='registry_private'::regnamespace;
DO $preflight$ BEGIN
 IF NOT EXISTS(SELECT 1 FROM storage.buckets WHERE id='member-documents' AND public=false)
 THEN RAISE EXCEPTION 'Private member-documents bucket required'; END IF;
END $preflight$;

-- Ordered tranche 1: Create review schema and guarded intake; old index transition only under coordinated write freeze
DO $prerequisite$ BEGIN
 IF to_regclass('public.unique_member_registry_idx') IS NULL OR to_regclass('public.uq_members_name_parish_ministries') IS NULL OR to_regprocedure('public.registry_admin_member_write_v1(text,jsonb)') IS NULL OR to_regprocedure('registry_private.registry_sync_member_mirror_v1(uuid)') IS NULL OR to_regclass('registry_private.identity_review_cases') IS NOT NULL THEN RAISE EXCEPTION 'Operational tranche prerequisite failed'; END IF;
END $prerequisite$;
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
  -- Exact same unit-cost edit-distance threshold; no phonetic approximation.
  -- PostgreSQL's bounded native function returns a value greater than the
  -- bound when the true distance exceeds it. Preserve the original reference
  -- algorithm for unusual legacy strings beyond the native 255-character limit.
  IF longest<=255 THEN
    RETURN extensions.levenshtein_less_equal(a,b,longest/5)<=longest/5;
  END IF;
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
 PERFORM registry_private.v2_assert_release_active();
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

-- Ordered tranche 2: Identity correction, batch and legacy case adoption
DO $prerequisite$ BEGIN
 IF to_regprocedure('public.registry_submit_registration_v2(uuid,jsonb)') IS NULL THEN RAISE EXCEPTION 'Operational tranche prerequisite failed'; END IF;
END $prerequisite$;
ALTER TABLE registry_private.identity_review_cases
 DROP CONSTRAINT identity_review_cases_operation_check,
 DROP CONSTRAINT identity_review_cases_source_check,
 ADD COLUMN target_member_id uuid REFERENCES public.members(id) ON DELETE RESTRICT,
 ADD COLUMN subject_snapshot jsonb,
 ADD COLUMN legacy_flag_id uuid UNIQUE REFERENCES public.duplicate_flags(id) ON DELETE RESTRICT,
 ADD COLUMN legacy_digest text,
 ADD CHECK(operation IN ('create','identity_update')),
 ADD CHECK(source IN ('individual','csv','identity_edit','legacy')),
 ADD CHECK ((operation='identity_update')=(target_member_id IS NOT NULL AND subject_snapshot IS NOT NULL)),
 ADD CHECK ((source='identity_edit')=(operation='identity_update')),
 ADD CHECK ((source='legacy')=(legacy_flag_id IS NOT NULL AND legacy_digest IS NOT NULL));
ALTER TABLE registry_private.identity_review_events DROP CONSTRAINT identity_review_events_event_type_check,
 ADD CHECK(event_type IN ('submitted','refreshed','same_person','different_person','discard','hold','refer_transfer','approve_identity_change'));
ALTER TABLE registry_private.identity_write_permits ADD COLUMN operation text NOT NULL DEFAULT 'create'
 CHECK(operation IN ('create','identity_update'));
CREATE TABLE registry_private.v2_import_owners(
 batch_id uuid PRIMARY KEY REFERENCES public.import_batches(id) ON DELETE RESTRICT,
 actor_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT
);
CREATE TABLE registry_private.v2_import_rows(
 batch_id uuid NOT NULL REFERENCES registry_private.v2_import_owners(batch_id) ON DELETE RESTRICT,
 row_number integer NOT NULL CHECK(row_number BETWEEN 1 AND 3000),
 payload_digest text NOT NULL,
 request_id uuid NOT NULL UNIQUE,
 outcome jsonb NOT NULL CHECK(outcome->>'status' IN ('created','review_required','rejected')),
 PRIMARY KEY(batch_id,row_number)
);
ALTER TABLE registry_private.v2_import_owners ENABLE ROW LEVEL SECURITY;
ALTER TABLE registry_private.v2_import_rows ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON registry_private.v2_import_owners,registry_private.v2_import_rows FROM PUBLIC,anon,authenticated;

CREATE FUNCTION registry_private.v2_subject(p_member uuid,p_lock boolean) RETURNS jsonb
LANGUAGE plpgsql VOLATILE SET search_path='' AS $$
DECLARE m public.members%ROWTYPE;
BEGIN
 IF p_lock THEN SELECT * INTO m FROM public.members WHERE id=p_member FOR UPDATE;
 ELSE SELECT * INTO m FROM public.members WHERE id=p_member; END IF;
 IF NOT FOUND THEN RETURN NULL; END IF;
 RETURN jsonb_build_object('member_id',m.id,'uid',m.uid,'first_name',m.first_name,'last_name',m.last_name,'parish',m.parish);
END $$;
CREATE FUNCTION registry_private.v2_case_candidates(p jsonb,excluded uuid) RETURNS jsonb
LANGUAGE sql VOLATILE SET search_path='' AS $$
 SELECT coalesce(jsonb_agg(x ORDER BY (x->>'member_id')::uuid),'[]'::jsonb)
 FROM jsonb_array_elements(registry_private.v2_candidates(p)) e(x)
 WHERE (x->>'member_id')::uuid IS DISTINCT FROM excluded
$$;
CREATE FUNCTION registry_private.v2_case_related(p jsonb,excluded uuid,subject_id uuid) RETURNS uuid[]
LANGUAGE sql VOLATILE SET search_path='' AS $$
 SELECT coalesce(array_agg(c.id ORDER BY c.id),'{}'::uuid[])
 FROM registry_private.identity_review_cases c WHERE c.id IS DISTINCT FROM excluded
 AND c.status IN ('pending','referred') AND (
 (subject_id IS NOT NULL AND c.target_member_id=subject_id) OR
 (registry_private.v2_names_similar(c.incoming_payload->>'first_name',p->>'first_name')
 AND registry_private.v2_names_similar(c.incoming_payload->>'last_name',p->>'last_name')))
$$;
CREATE OR REPLACE FUNCTION registry_private.v2_guard() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path='' AS $$
DECLARE p registry_private.identity_write_permits%ROWTYPE;
BEGIN
 IF TG_OP='UPDATE' THEN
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
       AND c.subject_snapshot=jsonb_build_object('member_id',OLD.id,'uid',OLD.uid,'first_name',OLD.first_name,'last_name',OLD.last_name,'parish',OLD.parish))
   THEN RAISE EXCEPTION 'Correction requires current independent v2 approval' USING ERRCODE='42501'; END IF;
   RETURN NEW;
 END IF;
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
CREATE FUNCTION registry_private.v2_submit_create(p_request_id uuid,p_data jsonb,p_source text) RETURNS jsonb
LANGUAGE plpgsql VOLATILE SET search_path='' AS $$
DECLARE a uuid; p jsonb; d text; o jsonb; s jsonb; related uuid[]; c uuid;
BEGIN
 a:=registry_private.v2_actor(); PERFORM registry_private.v2_lock();
 p:=registry_private.v2_validate(p_data);
 d:=registry_private.v2_digest(jsonb_build_object('op','create','source',p_source,'payload',p));
 o:=registry_private.v2_replay(a,p_request_id,d); IF o IS NOT NULL THEN RETURN o; END IF;
 s:=registry_private.v2_candidates(p); related:=registry_private.v2_related(p,NULL);
 IF jsonb_array_length(s)=0 AND cardinality(related)=0 THEN
  o:=registry_private.v2_create(a,p,NULL,NULL,NULL);
 ELSE
  INSERT INTO registry_private.identity_review_cases(submitted_by,source,incoming_payload,payload_digest,candidate_snapshot,related_case_ids)
  VALUES(a,p_source,p,registry_private.v2_digest(p),s,related) RETURNING id INTO c;
  PERFORM registry_private.v2_snapshot(c,1,s);
  PERFORM registry_private.v2_event(c,1,a,'submitted',NULL,NULL);
  o:=jsonb_build_object('status','review_required','case_id',c,'version',1);
 END IF;
 RETURN registry_private.v2_record(a,p_request_id,d,o);
END $$;
CREATE OR REPLACE FUNCTION public.registry_submit_registration_v2(p_request_id uuid,p_data jsonb) RETURNS jsonb
LANGUAGE sql SECURITY DEFINER VOLATILE SET search_path='' AS $$
 SELECT registry_private.v2_submit_create(p_request_id,p_data,'individual')
$$;
-- Conservative policy: every changed identity requires another reviewer, including
-- unique spelling changes. Exact no-op returns unchanged. A transfer is referred.
CREATE FUNCTION public.registry_submit_identity_change_v2(p_request_id uuid,p_member_id uuid,p_data jsonb,p_expected_subject jsonb) RETURNS jsonb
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
 IF p=old-'member_id'-'uid' THEN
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
CREATE FUNCTION public.registry_get_identity_subject_v2(p_member_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path='' AS $$
BEGIN PERFORM registry_private.v2_actor(); RETURN registry_private.v2_subject(p_member_id,false); END $$;

-- File ownership and source row ordinal are stable. No name-based row grouping.
-- Each chunk commits atomically. Only input-validation rejection is a durable
-- row-level rejection; unexpected database failures roll back the whole chunk.
CREATE FUNCTION registry_private.v2_batch_summary(b uuid) RETURNS jsonb
LANGUAGE sql VOLATILE SET search_path='' AS $$
 SELECT jsonb_build_object('batch_id',i.id,'status',i.status,'row_count',i.row_count,
 'created',count(r.row_number) FILTER(WHERE r.outcome->>'status'='created'),
 'review_required',count(r.row_number) FILTER(WHERE r.outcome->>'status'='review_required'),
 'rejected',count(r.row_number) FILTER(WHERE r.outcome->>'status'='rejected'),
 'not_submitted',i.row_count-count(r.row_number),
 'unresolved',count(r.row_number) FILTER(WHERE r.outcome->>'status'='review_required' AND c.status IN ('pending','referred')))
 FROM public.import_batches i LEFT JOIN registry_private.v2_import_rows r ON r.batch_id=i.id
 LEFT JOIN registry_private.identity_review_cases c ON c.id=(r.outcome->>'case_id')::uuid
 WHERE i.id=b GROUP BY i.id,i.status,i.row_count
$$;
CREATE FUNCTION public.registry_submit_batch_v2(p_request_id uuid,p_file_hash text,p_file_name text,p_row_count integer,p_rows jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path='' AS $$
DECLARE a uuid; h text; fname text; d text; b public.import_batches%ROWTYPE; item jsonb; n integer;
 row_d text; prior registry_private.v2_import_rows%ROWTYPE; inner_key uuid; result jsonb; o jsonb; validated jsonb;
 outcomes jsonb:='[]'; total integer; created_count integer; review_count integer;
BEGIN
 a:=registry_private.v2_actor(); PERFORM registry_private.v2_lock();
 h:=lower(p_file_hash); fname:=btrim(p_file_name);
 IF h IS NULL OR h !~ '^[0-9a-f]{64}$' OR fname IS NULL OR length(fname) NOT BETWEEN 1 AND 240
 OR p_row_count IS NULL OR p_row_count NOT BETWEEN 1 AND 3000 OR p_rows IS NULL
 OR jsonb_typeof(p_rows)<>'array' THEN RAISE EXCEPTION 'Invalid batch metadata' USING ERRCODE='22023'; END IF;
 IF jsonb_array_length(p_rows) NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'Chunk must contain 1 to 100 source rows' USING ERRCODE='22023'; END IF;
 FOR item IN SELECT value FROM jsonb_array_elements(p_rows) LOOP
  IF jsonb_typeof(item)<>'object' OR jsonb_typeof(item->'row_number') IS DISTINCT FROM 'number'
  OR coalesce(item->>'row_number','') !~ '^[0-9]{1,4}$' OR NOT item ? 'data'
  THEN RAISE EXCEPTION 'Invalid source row envelope' USING ERRCODE='22023'; END IF;
  IF EXISTS(SELECT 1 FROM jsonb_object_keys(item) k(key) WHERE key NOT IN ('row_number','data'))
  OR (item->>'row_number')::integer NOT BETWEEN 1 AND p_row_count
  THEN RAISE EXCEPTION 'Invalid source row number or fields' USING ERRCODE='22023'; END IF;
 END LOOP;
 IF (SELECT count(DISTINCT (x->>'row_number')::integer) FROM jsonb_array_elements(p_rows) e(x))<>jsonb_array_length(p_rows)
 THEN RAISE EXCEPTION 'Duplicate row ordinal in chunk' USING ERRCODE='22023'; END IF;
 d:=registry_private.v2_digest(jsonb_build_object('op','batch','hash',h,'name',fname,'row_count',p_row_count,'rows',p_rows));
 o:=registry_private.v2_replay(a,p_request_id,d); IF o IS NOT NULL THEN RETURN o; END IF;
 SELECT * INTO b FROM public.import_batches WHERE file_hash=h FOR UPDATE;
 IF FOUND THEN
  IF NOT EXISTS(SELECT 1 FROM registry_private.v2_import_owners WHERE batch_id=b.id AND actor_id=a)
  THEN RAISE EXCEPTION 'File already registered or unavailable' USING ERRCODE='42501'; END IF;
  IF b.row_count<>p_row_count OR b.file_name IS DISTINCT FROM fname THEN RAISE EXCEPTION 'Batch metadata conflict' USING ERRCODE='22023'; END IF;
 ELSE
  INSERT INTO public.import_batches(file_hash,file_name,row_count,unique_inserted,duplicates_routed,status)
  VALUES(h,fname,p_row_count,0,0,'processing') RETURNING * INTO b;
  INSERT INTO registry_private.v2_import_owners(batch_id,actor_id) VALUES(b.id,a);
 END IF;
 FOR item IN SELECT value FROM jsonb_array_elements(p_rows) ORDER BY (value->>'row_number')::integer LOOP
  n:=(item->>'row_number')::integer; row_d:=registry_private.v2_digest(item->'data');
  SELECT * INTO prior FROM registry_private.v2_import_rows WHERE batch_id=b.id AND row_number=n;
  IF FOUND THEN
   IF prior.payload_digest<>row_d THEN RAISE EXCEPTION 'Source row payload conflict' USING ERRCODE='22023'; END IF;
   result:=prior.outcome;
  ELSE
   IF b.status='completed' THEN RAISE EXCEPTION 'Completed batch cannot accept new rows' USING ERRCODE='22023'; END IF;
   inner_key:=gen_random_uuid(); validated:=NULL; result:=NULL;
   BEGIN validated:=registry_private.v2_validate(item->'data');
   EXCEPTION WHEN invalid_parameter_value THEN result:=jsonb_build_object('status','rejected','code','invalid_registration'); END;
   IF result IS NULL THEN result:=registry_private.v2_submit_create(inner_key,validated,'csv'); END IF;
   INSERT INTO registry_private.v2_import_rows(batch_id,row_number,payload_digest,request_id,outcome)
   VALUES(b.id,n,row_d,inner_key,result);
  END IF;
  outcomes:=outcomes||jsonb_build_array(jsonb_build_object('row_number',n,'outcome',result));
 END LOOP;
 SELECT count(*),count(*) FILTER(WHERE outcome->>'status'='created'),
 count(*) FILTER(WHERE outcome->>'status'='review_required')
 INTO total,created_count,review_count FROM registry_private.v2_import_rows WHERE batch_id=b.id;
 UPDATE public.import_batches SET unique_inserted=created_count,duplicates_routed=review_count,
 status=CASE WHEN total=p_row_count THEN 'completed' ELSE 'processing' END,
 completed_at=CASE WHEN total=p_row_count THEN coalesce(completed_at,transaction_timestamp()) ELSE NULL END
 WHERE id=b.id;
 o:=jsonb_build_object('status','accepted','batch_id',b.id,'rows',outcomes,'summary',registry_private.v2_batch_summary(b.id));
 RETURN registry_private.v2_record(a,p_request_id,d,o);
END $$;
CREATE FUNCTION public.registry_get_batch_outcome_v2(p_batch_id uuid,p_after integer DEFAULT 0,p_limit integer DEFAULT 100) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path='' AS $$
DECLARE a uuid; rows jsonb;
BEGIN
 a:=registry_private.v2_actor();
 IF p_after IS NULL OR p_after NOT BETWEEN 0 AND 3000 OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100
 THEN RAISE EXCEPTION 'Invalid page' USING ERRCODE='22023'; END IF;
 IF NOT EXISTS(SELECT 1 FROM registry_private.v2_import_owners WHERE batch_id=p_batch_id AND actor_id=a)
 THEN RETURN jsonb_build_object('status','not_found'); END IF;
 SELECT coalesce(jsonb_agg(to_jsonb(q) ORDER BY q.row_number),'[]'::jsonb) INTO rows
 FROM (SELECT row_number,outcome FROM registry_private.v2_import_rows WHERE batch_id=p_batch_id AND row_number>p_after ORDER BY row_number LIMIT p_limit) q;
 RETURN jsonb_build_object('status','found','summary',registry_private.v2_batch_summary(p_batch_id),'rows',rows);
END $$;

-- Legacy flags have no trustworthy historical submitter in this schema.
-- The adopting admin is the recorded submitter, and a different active reviewer
-- must resolve the new case. Original flag data/created_at/ID never rewritten.
-- Unsupported legacy shapes are preserved for manual supervised reconciliation.
CREATE FUNCTION public.registry_list_legacy_duplicate_flags_v2(p_after uuid DEFAULT NULL,p_limit integer DEFAULT 50) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path='' AS $$
DECLARE rows jsonb;
BEGIN
 PERFORM registry_private.v2_actor();
 IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'Invalid page size' USING ERRCODE='22023'; END IF;
 SELECT coalesce(jsonb_agg(to_jsonb(q) ORDER BY q.flag_id),'[]'::jsonb) INTO rows
 FROM (SELECT f.id AS flag_id,f.existing_member_id,f.created_at,c.id AS case_id,
 CASE WHEN c.id IS NOT NULL THEN c.status ELSE 'unadopted' END AS status
 FROM public.duplicate_flags f LEFT JOIN registry_private.identity_review_cases c ON c.legacy_flag_id=f.id
 WHERE f.resolved IS NOT TRUE AND (p_after IS NULL OR f.id>p_after) ORDER BY f.id LIMIT p_limit) q;
 RETURN rows;
END $$;
CREATE FUNCTION public.registry_adopt_legacy_duplicate_v2(p_request_id uuid,p_flag_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path='' AS $$
DECLARE a uuid; f public.duplicate_flags%ROWTYPE; p jsonb; d text; o jsonb; s jsonb; related uuid[]; c registry_private.identity_review_cases%ROWTYPE; cid uuid;
BEGIN
 a:=registry_private.v2_actor(); PERFORM registry_private.v2_lock();
 IF p_flag_id IS NULL THEN RAISE EXCEPTION 'Legacy flag ID required' USING ERRCODE='22023'; END IF;
 d:=registry_private.v2_digest(jsonb_build_object('op','adopt_legacy','flag_id',p_flag_id));
 o:=registry_private.v2_replay(a,p_request_id,d); IF o IS NOT NULL THEN RETURN o; END IF;
 SELECT * INTO f FROM public.duplicate_flags WHERE id=p_flag_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Legacy flag unavailable' USING ERRCODE='22023'; END IF;
 SELECT * INTO c FROM registry_private.identity_review_cases WHERE legacy_flag_id=f.id;
 IF FOUND THEN
  RETURN registry_private.v2_record(a,p_request_id,d,jsonb_build_object('status','already_adopted','case_id',c.id,'version',c.version));
 END IF;
 IF f.resolved IS TRUE THEN RETURN registry_private.v2_record(a,p_request_id,d,jsonb_build_object('status','legacy_already_closed')); END IF;
 BEGIN
  p:=registry_private.v2_validate(jsonb_build_object('first_name',f.incoming_data->'first_name','last_name',f.incoming_data->'last_name',
  'parish',f.incoming_data->'parish','service_year',f.incoming_data->'service_year','ministries',f.incoming_data->'ministries',
  'notes',f.incoming_data->'notes'));
 EXCEPTION WHEN invalid_parameter_value THEN
  RETURN registry_private.v2_record(a,p_request_id,d,jsonb_build_object('status','legacy_needs_manual_review','flag_id',f.id));
 END;
 s:=registry_private.v2_candidates(p); related:=registry_private.v2_related(p,NULL);
 -- Existing referenced record must still be in current candidates; otherwise
 -- leave flag open for supervised manual work, never silently relink.
 IF f.existing_member_id IS NULL OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(s) e(x) WHERE (x->>'member_id')::uuid=f.existing_member_id)
 THEN RETURN registry_private.v2_record(a,p_request_id,d,jsonb_build_object('status','legacy_needs_manual_review','flag_id',f.id)); END IF;
 INSERT INTO registry_private.identity_review_cases(source,submitted_by,incoming_payload,payload_digest,candidate_snapshot,related_case_ids,legacy_flag_id,legacy_digest)
 VALUES('legacy',a,p,registry_private.v2_digest(p),s,related,f.id,registry_private.v2_digest(to_jsonb(f))) RETURNING id INTO cid;
 PERFORM registry_private.v2_snapshot(cid,1,s);
 PERFORM registry_private.v2_event(cid,1,a,'submitted','Legacy flag adopted; original submitter unavailable',NULL);
 RETURN registry_private.v2_record(a,p_request_id,d,jsonb_build_object('status','review_required','case_id',cid,'version',1));
END $$;

CREATE OR REPLACE FUNCTION public.registry_get_identity_review_v2(p_case_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path='' AS $$
DECLARE c registry_private.identity_review_cases%ROWTYPE;
BEGIN
 PERFORM registry_private.v2_actor();
 SELECT * INTO c FROM registry_private.identity_review_cases WHERE id=p_case_id;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','not_found'); END IF;
 RETURN jsonb_build_object('case_id',c.id,'status',c.status,'version',c.version,'submitted_by',c.submitted_by,
 'submitted_at',c.submitted_at,'operation',c.operation,'source',c.source,'target_member_id',c.target_member_id,'subject',c.subject_snapshot,'legacy_flag_id',c.legacy_flag_id,'incoming',c.incoming_payload,'candidates',c.candidate_snapshot,
 'related_case_ids',to_jsonb(c.related_case_ids),'result_member_id',c.result_member_id);
END $$;
CREATE OR REPLACE FUNCTION public.registry_resolve_identity_review_v2(p_request_id uuid,p_case_id uuid,p_expected_version integer,
 p_decision text,p_target_candidate_id uuid,p_reason text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path='' AS $$
DECLARE a uuid; c registry_private.identity_review_cases%ROWTYPE; s jsonb; related uuid[]; d text;
 o jsonb; r text; mid uuid; target public.members%ROWTYPE; next_status text; subject_now jsonb; legacy_row public.duplicate_flags%ROWTYPE;
BEGIN
 a:=registry_private.v2_actor(true); PERFORM registry_private.v2_lock();
 r:=btrim(p_reason);
 IF p_case_id IS NULL OR p_expected_version IS NULL OR p_expected_version<1 OR
 p_decision IS NULL OR p_decision NOT IN ('same_person','different_person','discard','hold','refer_transfer','approve_identity_change')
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
-- Explicit execute privileges on new helpers and public entrypoints.
DO $priv$ DECLARE f record; BEGIN
 FOR f IN SELECT p.oid::regprocedure AS signature FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
 WHERE n.nspname='registry_private' AND left(p.proname,3)='v2_'
 LOOP EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC,anon,authenticated',f.signature); END LOOP;
END $priv$;
REVOKE ALL ON FUNCTION public.registry_submit_identity_change_v2(uuid,uuid,jsonb,jsonb),
 public.registry_get_identity_subject_v2(uuid),public.registry_submit_batch_v2(uuid,text,text,integer,jsonb),
 public.registry_get_batch_outcome_v2(uuid,integer,integer),public.registry_list_legacy_duplicate_flags_v2(uuid,integer),
 public.registry_adopt_legacy_duplicate_v2(uuid,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.registry_submit_identity_change_v2(uuid,uuid,jsonb,jsonb),
 public.registry_get_identity_subject_v2(uuid),public.registry_submit_batch_v2(uuid,text,text,integer,jsonb),
 public.registry_get_batch_outcome_v2(uuid,integer,integer),public.registry_list_legacy_duplicate_flags_v2(uuid,integer),
 public.registry_adopt_legacy_duplicate_v2(uuid,uuid) TO authenticated;

-- Ordered tranche 3: Effective core write privileges, revision snapshots, review evidence
DO $prerequisite$ BEGIN
 IF to_regprocedure('public.registry_submit_identity_change_v2(uuid,uuid,jsonb,jsonb)') IS NULL THEN RAISE EXCEPTION 'Operational tranche prerequisite failed'; END IF;
END $prerequisite$;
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

-- Ordered tranche 4: Matching optimization
DO $prerequisite$ BEGIN
 IF to_regclass('registry_private.v2_review_evidence') IS NULL THEN RAISE EXCEPTION 'Operational tranche prerequisite failed'; END IF;
END $prerequisite$;
CREATE OR REPLACE FUNCTION registry_private.v2_candidates(p jsonb) RETURNS jsonb
LANGUAGE sql VOLATILE SET search_path='' AS $$
 WITH first_names AS MATERIALIZED (
  SELECT DISTINCT first_name COLLATE pg_catalog."C" AS name FROM public.members
 ), first_matches AS MATERIALIZED (
  SELECT name FROM first_names WHERE registry_private.v2_names_similar(name,p->>'first_name')
 ), eligible AS MATERIALIZED (
  SELECT m.* FROM public.members m JOIN first_matches f ON m.first_name COLLATE pg_catalog."C"=f.name
 ), last_names AS MATERIALIZED (
  SELECT DISTINCT last_name COLLATE pg_catalog."C" AS name FROM eligible
 ), last_matches AS MATERIALIZED (
  SELECT name FROM last_names WHERE registry_private.v2_names_similar(name,p->>'last_name')
 )
 SELECT coalesce(jsonb_agg(jsonb_build_object('member_id',m.id,'uid',m.uid,
 'first_name',m.first_name,'last_name',m.last_name,'parish',m.parish,'identity_revision',m.identity_revision,
 'match_kind',CASE WHEN registry_private.v2_name_normalize(m.first_name)=registry_private.v2_name_normalize(p->>'first_name')
 AND registry_private.v2_name_normalize(m.last_name)=registry_private.v2_name_normalize(p->>'last_name')
 THEN CASE WHEN registry_private.v2_name_normalize(m.parish)=registry_private.v2_name_normalize(p->>'parish')
 THEN 'exact' ELSE 'cross_parish' END ELSE 'similar' END) ORDER BY m.id),'[]'::jsonb)
 FROM eligible m JOIN last_matches l ON m.last_name COLLATE pg_catalog."C"=l.name
$$;
CREATE OR REPLACE FUNCTION registry_private.v2_case_related(p jsonb,excluded uuid,subject_id uuid) RETURNS uuid[]
LANGUAGE sql VOLATILE SET search_path='' AS $$
 WITH open_cases AS MATERIALIZED (
  SELECT id,target_member_id,incoming_payload->>'first_name' AS first_name,incoming_payload->>'last_name' AS last_name
  FROM registry_private.identity_review_cases WHERE id IS DISTINCT FROM excluded AND status IN ('pending','referred')
 ), distinct_names AS MATERIALIZED (
  SELECT DISTINCT first_name COLLATE pg_catalog."C" AS first_name,last_name COLLATE pg_catalog."C" AS last_name FROM open_cases
 ), matching AS MATERIALIZED (
  SELECT first_name,last_name FROM distinct_names WHERE registry_private.v2_names_similar(first_name,p->>'first_name')
   AND registry_private.v2_names_similar(last_name,p->>'last_name')
 )
 SELECT coalesce(array_agg(c.id ORDER BY c.id),'{}'::uuid[]) FROM open_cases c
 WHERE (subject_id IS NOT NULL AND c.target_member_id=subject_id) OR EXISTS(
  SELECT 1 FROM matching m WHERE c.first_name COLLATE pg_catalog."C"=m.first_name AND c.last_name COLLATE pg_catalog."C"=m.last_name)
$$;
-- v2_related is called from intake/legacy adoption; delegate to equivalent case matcher.
CREATE OR REPLACE FUNCTION registry_private.v2_related(p jsonb,excluded uuid) RETURNS uuid[]
LANGUAGE sql VOLATILE SET search_path='' AS $$
 SELECT registry_private.v2_case_related(p,excluded,NULL::uuid)
$$;
-- All existing function privileges preserved; explicitly fence API roles.
REVOKE ALL ON FUNCTION registry_private.v2_candidates(jsonb),registry_private.v2_case_related(jsonb,uuid,uuid),
 registry_private.v2_related(jsonb,uuid) FROM PUBLIC,anon,authenticated;

-- Ordered tranche 5: Existing document receipts and custody
DO $prerequisite$ BEGIN
 IF to_regclass('registry_private.v2_review_evidence') IS NULL OR to_regclass('storage.buckets') IS NULL THEN RAISE EXCEPTION 'Operational tranche prerequisite failed'; END IF;
END $prerequisite$;
CREATE TABLE registry_private.v2_evidence_custodian_grants(
 user_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE RESTRICT,
 granted_by uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
 granted_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 active boolean NOT NULL DEFAULT true,
 revoked_at timestamptz,
 CHECK(user_id<>granted_by),
 CHECK((active AND revoked_at IS NULL) OR (NOT active AND revoked_at IS NOT NULL))
);
CREATE TABLE registry_private.v2_existing_document_receipts(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 case_id uuid NOT NULL REFERENCES registry_private.identity_review_cases(id) ON DELETE RESTRICT,
 case_version integer NOT NULL CHECK(case_version>0),
 payload_digest text NOT NULL CHECK(payload_digest ~ '^[0-9a-f]{64}$'),
 candidate_digest text NOT NULL CHECK(candidate_digest ~ '^[0-9a-f]{64}$'),
 upstream_reference uuid NOT NULL,
 source_kind text NOT NULL CHECK(source_kind IN ('recommendation_letter','registration_document')),
 bucket_id text NOT NULL CHECK(false), -- Restricted launch: no document-receipt issuer approved.
 object_path text NOT NULL,
 object_id uuid NOT NULL,
 object_version text NOT NULL CHECK(length(object_version)>0),
 metadata_digest text NOT NULL CHECK(metadata_digest ~ '^[0-9a-f]{64}$'),
 byte_sha256 text NOT NULL CHECK(byte_sha256 ~ '^[0-9a-f]{64}$'),
 byte_size bigint NOT NULL CHECK(byte_size BETWEEN 1 AND 5242880),
 previously_submitted_at timestamptz NOT NULL,
 issued_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 expires_at timestamptz NOT NULL,
 CHECK(expires_at>issued_at AND expires_at<=issued_at+interval '15 minutes'),
 UNIQUE(case_id,case_version,upstream_reference,object_id,object_version,byte_sha256)
);
CREATE TABLE registry_private.v2_document_attestations(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 receipt_id uuid NOT NULL UNIQUE REFERENCES registry_private.v2_existing_document_receipts(id) ON DELETE RESTRICT,
 custodian_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
 request_id uuid NOT NULL,
 attestation text NOT NULL CHECK(attestation='supports_incoming_identity'),
 reason text NOT NULL CHECK(length(btrim(reason)) BETWEEN 12 AND 500),
 attested_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 UNIQUE(custodian_id,request_id)
);
ALTER TABLE registry_private.v2_evidence_custodian_grants ENABLE ROW LEVEL SECURITY;
ALTER TABLE registry_private.v2_existing_document_receipts ENABLE ROW LEVEL SECURITY;
ALTER TABLE registry_private.v2_document_attestations ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON registry_private.v2_evidence_custodian_grants,registry_private.v2_existing_document_receipts,registry_private.v2_document_attestations FROM PUBLIC,anon,authenticated,service_role;
DO $$ DECLARE t regclass; BEGIN
 FOREACH t IN ARRAY ARRAY['registry_private.v2_existing_document_receipts'::regclass,'registry_private.v2_document_attestations'::regclass] LOOP
 EXECUTE format('CREATE TRIGGER v2_document_immutable BEFORE UPDATE OR DELETE ON %s FOR EACH ROW EXECUTE FUNCTION registry_private.v2_forbid_destructive()',t);
 EXECUTE format('CREATE TRIGGER v2_document_no_truncate BEFORE TRUNCATE ON %s FOR EACH STATEMENT EXECUTE FUNCTION registry_private.v2_forbid_destructive()',t);
 END LOOP;
END $$;
-- Read stable, relevant Storage metadata only, not signed URLs or file contents.
-- Do not mutate Supabase-managed storage schema.
CREATE FUNCTION registry_private.v2_document_metadata(p_bucket text,p_path text) RETURNS jsonb
LANGUAGE sql VOLATILE SET search_path='' AS $$
 SELECT jsonb_build_object('id',o.id,'version',to_jsonb(o)->>'version',
 'created_at',o.created_at,'updated_at',o.updated_at,'metadata',o.metadata,'bucket_public',b.public)
 FROM storage.objects o JOIN storage.buckets b ON b.id=o.bucket_id
 WHERE o.bucket_id=p_bucket AND o.name=p_path AND b.public=false
$$;
-- Existing-document receipt issuance deliberately unavailable in restricted launch.
CREATE FUNCTION registry_private.v2_document_receipt_current(r registry_private.v2_existing_document_receipts,c registry_private.identity_review_cases) RETURNS boolean
LANGUAGE plpgsql VOLATILE SET search_path='' AS $$
DECLARE m jsonb;
BEGIN
 IF r.case_id<>c.id OR r.case_version<>c.version OR c.status<>'pending' OR c.operation<>'create' OR c.source='legacy'
 OR r.payload_digest<>c.payload_digest OR r.candidate_digest<>registry_private.v2_digest(c.candidate_snapshot)
 OR clock_timestamp()>=r.expires_at THEN RETURN false; END IF;
 m:=registry_private.v2_document_metadata(r.bucket_id,r.object_path);
 RETURN m IS NOT NULL AND m->>'id'=r.object_id::text AND m->>'version'=r.object_version
 AND registry_private.v2_digest(m)=r.metadata_digest
 AND registry_private.v2_candidates(c.incoming_payload)=c.candidate_snapshot
 AND registry_private.v2_related(c.incoming_payload,c.id)=c.related_case_ids;
END $$;
CREATE FUNCTION public.registry_attest_existing_document_v2(p_request_id uuid,p_receipt_id uuid,p_reason text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path='' AS $$
DECLARE a uuid; r registry_private.v2_existing_document_receipts%ROWTYPE; c registry_private.identity_review_cases%ROWTYPE;
 d text; o jsonb; att uuid; reason text:=btrim(p_reason);
BEGIN
 a:=registry_private.v2_actor();
 PERFORM 1 FROM registry_private.v2_evidence_custodian_grants WHERE user_id=a AND active AND revoked_at IS NULL FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Evidence custodian required' USING ERRCODE='42501'; END IF;
 PERFORM registry_private.v2_lock();
 IF p_receipt_id IS NULL OR reason IS NULL OR length(reason) NOT BETWEEN 12 AND 500 THEN RAISE EXCEPTION 'Invalid attestation' USING ERRCODE='22023'; END IF;
 SELECT * INTO r FROM registry_private.v2_existing_document_receipts WHERE id=p_receipt_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Receipt unavailable' USING ERRCODE='22023'; END IF;
 SELECT * INTO c FROM registry_private.identity_review_cases WHERE id=r.case_id FOR UPDATE;
 IF c.submitted_by=a THEN RAISE EXCEPTION 'Independent custodian required' USING ERRCODE='42501'; END IF;
 d:=registry_private.v2_digest(jsonb_build_object('op','attest_existing_document','receipt',r.id,'reason',reason));
 o:=registry_private.v2_replay(a,p_request_id,d); IF o IS NOT NULL THEN RETURN o; END IF;
 IF registry_private.v2_document_receipt_current(r,c) IS NOT TRUE THEN RAISE EXCEPTION 'Evidence receipt no longer current' USING ERRCODE='22023'; END IF;
 IF EXISTS(SELECT 1 FROM registry_private.v2_document_attestations WHERE receipt_id=r.id) THEN RAISE EXCEPTION 'Receipt already attested' USING ERRCODE='22023'; END IF;
 INSERT INTO registry_private.v2_document_attestations(receipt_id,custodian_id,request_id,attestation,reason)
 VALUES(r.id,a,p_request_id,'supports_incoming_identity',reason) RETURNING id INTO att;
 RETURN registry_private.v2_record(a,p_request_id,d,jsonb_build_object('status','attested','attestation_id',att,'receipt_id',r.id,'case_id',c.id,'version',c.version));
END $$;
-- Return only a case-scoped reference and digest to an independent reviewer.
-- No general Storage path disclosure, new personal identifiers or document URLs.
CREATE FUNCTION public.registry_get_incoming_evidence_references_v2(p_case_id uuid,p_expected_version integer) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path='' AS $$
DECLARE a uuid; c registry_private.identity_review_cases%ROWTYPE; refs jsonb;
BEGIN
 a:=registry_private.v2_actor(true);
 SELECT * INTO c FROM registry_private.identity_review_cases WHERE id=p_case_id;
 IF NOT FOUND OR c.submitted_by=a THEN RAISE EXCEPTION 'Independent reviewer required' USING ERRCODE='42501'; END IF;
 IF c.version IS DISTINCT FROM p_expected_version OR c.status<>'pending' THEN RETURN jsonb_build_object('status','stale','version',c.version); END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('receipt_id',r.id,'attestation_id',t.id,'source_kind',r.source_kind,
 'byte_sha256',r.byte_sha256,'byte_size',r.byte_size,'custodian_id',t.custodian_id,'expires_at',r.expires_at) ORDER BY r.id),'[]'::jsonb)
 INTO refs FROM registry_private.v2_existing_document_receipts r
 JOIN registry_private.v2_document_attestations t ON t.receipt_id=r.id
 JOIN registry_private.v2_evidence_custodian_grants g ON g.user_id=t.custodian_id AND g.active AND g.revoked_at IS NULL
 JOIN registry_private.registration_administrators ra ON ra.user_id=t.custodian_id AND ra.active AND ra.revoked_at IS NULL
 WHERE r.case_id=c.id AND t.custodian_id<>a AND t.custodian_id<>c.submitted_by
 AND registry_private.v2_document_receipt_current(r,c);
 RETURN jsonb_build_object('status','found','case_id',c.id,'version',c.version,'references',refs,'terminal_authorized',false);
END $$;
-- No path from reference availability to terminal approval in this tranche.
-- Keep Separate remains blocked until a trusted immutable-version issuer and
-- atomic consumption protocol are independently verified.
REVOKE ALL ON FUNCTION registry_private.v2_document_metadata(text,text),
 registry_private.v2_document_receipt_current(registry_private.v2_existing_document_receipts,registry_private.identity_review_cases)
 FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.registry_attest_existing_document_v2(uuid,uuid,text),
 public.registry_get_incoming_evidence_references_v2(uuid,integer) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.registry_attest_existing_document_v2(uuid,uuid,text),
 public.registry_get_incoming_evidence_references_v2(uuid,integer) TO authenticated;

-- Ordered tranche 6: Legacy supervision
DO $prerequisite$ BEGIN
 IF to_regclass('registry_private.v2_review_evidence') IS NULL THEN RAISE EXCEPTION 'Operational tranche prerequisite failed'; END IF;
END $prerequisite$;
-- Proposed separate supervisor capability; fixture/operator provisioning only.
-- No authority to create grants is exposed through an RPC.
CREATE TABLE registry_private.v2_legacy_supervisor_grants (
 user_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE RESTRICT,
 granted_by uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
 granted_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 active boolean NOT NULL DEFAULT true,
 revoked_at timestamptz,
 CHECK(user_id<>granted_by),
 CHECK((active AND revoked_at IS NULL) OR (NOT active AND revoked_at IS NOT NULL))
);
CREATE TABLE registry_private.v2_legacy_escalations (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 case_id uuid NOT NULL REFERENCES registry_private.identity_review_cases(id) ON DELETE RESTRICT,
 case_version integer NOT NULL CHECK(case_version>0),
 reviewer_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
 source_digest text NOT NULL CHECK(source_digest ~ '^[0-9a-f]{64}$'),
 observed_digest text NOT NULL CHECK(observed_digest ~ '^[0-9a-f]{64}$'),
 provenance text NOT NULL CHECK(provenance IN ('unknown_submitter','changed_source')),
 reason text NOT NULL CHECK(length(btrim(reason)) BETWEEN 12 AND 500),
 status text NOT NULL DEFAULT 'awaiting_supervisor' CHECK(status IN ('awaiting_supervisor','supervised_hold','stale')),
 supervisor_id uuid REFERENCES auth.users(id) ON DELETE RESTRICT,
 supervisor_reason text CHECK(length(btrim(supervisor_reason)) BETWEEN 12 AND 500),
 opened_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 decided_at timestamptz,
 CHECK(supervisor_id IS NULL OR supervisor_id<>reviewer_id),
 CHECK((status='awaiting_supervisor' AND supervisor_id IS NULL AND supervisor_reason IS NULL AND decided_at IS NULL)
 OR (status IN ('supervised_hold','stale') AND supervisor_id IS NOT NULL AND supervisor_reason IS NOT NULL AND decided_at IS NOT NULL))
);
CREATE UNIQUE INDEX v2_legacy_escalation_active ON registry_private.v2_legacy_escalations(case_id)
 WHERE status='awaiting_supervisor';
CREATE TABLE registry_private.v2_legacy_escalation_events (
 seq bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 escalation_id uuid NOT NULL REFERENCES registry_private.v2_legacy_escalations(id) ON DELETE RESTRICT,
 actor_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
 request_id uuid NOT NULL,
 event_type text NOT NULL CHECK(event_type IN ('opened','supervised_hold','stale')),
 flag_digest text NOT NULL CHECK(flag_digest ~ '^[0-9a-f]{64}$'),
 case_version integer NOT NULL,
 happened_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 UNIQUE(actor_id,request_id)
);
ALTER TABLE registry_private.v2_legacy_supervisor_grants ENABLE ROW LEVEL SECURITY;
ALTER TABLE registry_private.v2_legacy_escalations ENABLE ROW LEVEL SECURITY;
ALTER TABLE registry_private.v2_legacy_escalation_events ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON registry_private.v2_legacy_supervisor_grants,registry_private.v2_legacy_escalations,registry_private.v2_legacy_escalation_events FROM PUBLIC,anon,authenticated;
CREATE TRIGGER v2_legacy_event_immutable BEFORE UPDATE OR DELETE ON registry_private.v2_legacy_escalation_events
 FOR EACH ROW EXECUTE FUNCTION registry_private.v2_forbid_destructive();
CREATE TRIGGER v2_legacy_event_no_truncate BEFORE TRUNCATE ON registry_private.v2_legacy_escalation_events
 FOR EACH STATEMENT EXECUTE FUNCTION registry_private.v2_forbid_destructive();
CREATE TRIGGER v2_legacy_escalation_no_delete BEFORE DELETE ON registry_private.v2_legacy_escalations
 FOR EACH ROW EXECUTE FUNCTION registry_private.v2_forbid_destructive();
CREATE TRIGGER v2_legacy_escalation_no_truncate BEFORE TRUNCATE ON registry_private.v2_legacy_escalations
 FOR EACH STATEMENT EXECUTE FUNCTION registry_private.v2_forbid_destructive();

CREATE FUNCTION public.registry_escalate_legacy_case_v2(p_request_id uuid,p_case_id uuid,p_expected_version integer,p_reason text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path='' AS $$
DECLARE a uuid; c registry_private.identity_review_cases%ROWTYPE; f public.duplicate_flags%ROWTYPE;
 d text; o jsonb; obs text; e uuid; r text:=btrim(p_reason);
BEGIN
 a:=registry_private.v2_actor(true); PERFORM registry_private.v2_lock();
 IF p_case_id IS NULL OR p_expected_version IS NULL OR p_expected_version<1 OR r IS NULL OR length(r) NOT BETWEEN 12 AND 500
 THEN RAISE EXCEPTION 'Invalid legacy escalation' USING ERRCODE='22023'; END IF;
 d:=registry_private.v2_digest(jsonb_build_object('op','legacy_escalate','case',p_case_id,'version',p_expected_version,'reason',r));
 o:=registry_private.v2_replay(a,p_request_id,d); IF o IS NOT NULL THEN RETURN o; END IF;
 SELECT * INTO c FROM registry_private.identity_review_cases WHERE id=p_case_id FOR UPDATE;
 IF NOT FOUND OR c.source<>'legacy' OR c.submitted_by=a THEN RAISE EXCEPTION 'Independent legacy reviewer required' USING ERRCODE='42501'; END IF;
 IF c.status NOT IN ('pending','referred') OR c.version<>p_expected_version THEN
 RETURN registry_private.v2_record(a,p_request_id,d,jsonb_build_object('status','stale','version',c.version)); END IF;
 SELECT * INTO f FROM public.duplicate_flags WHERE id=c.legacy_flag_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Legacy source unavailable' USING ERRCODE='22023'; END IF;
 obs:=registry_private.v2_digest(to_jsonb(f));
 IF EXISTS(SELECT 1 FROM registry_private.v2_legacy_escalations WHERE case_id=c.id AND status='awaiting_supervisor')
 THEN RAISE EXCEPTION 'Existing escalation requires supervisor action' USING ERRCODE='22023'; END IF;
 INSERT INTO registry_private.v2_legacy_escalations(case_id,case_version,reviewer_id,source_digest,observed_digest,provenance,reason)
 VALUES(c.id,c.version,a,c.legacy_digest,obs,CASE WHEN obs=c.legacy_digest THEN 'unknown_submitter' ELSE 'changed_source' END,r)
 RETURNING id INTO e;
 INSERT INTO registry_private.v2_legacy_escalation_events(escalation_id,actor_id,request_id,event_type,flag_digest,case_version)
 VALUES(e,a,p_request_id,'opened',obs,c.version);
 RETURN registry_private.v2_record(a,p_request_id,d,jsonb_build_object('status','awaiting_supervisor','escalation_id',e,'case_id',c.id,'version',c.version));
END $$;

CREATE FUNCTION public.registry_get_legacy_escalation_v2(p_escalation_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path='' AS $$
DECLARE a uuid; e registry_private.v2_legacy_escalations%ROWTYPE; c registry_private.identity_review_cases%ROWTYPE;
BEGIN
 a:=registry_private.v2_actor(true);
 SELECT * INTO e FROM registry_private.v2_legacy_escalations WHERE id=p_escalation_id;
 IF NOT FOUND THEN RETURN jsonb_build_object('status','not_found'); END IF;
 SELECT * INTO c FROM registry_private.identity_review_cases WHERE id=e.case_id;
 IF a<>e.reviewer_id AND (a=c.submitted_by OR NOT EXISTS(SELECT 1 FROM registry_private.v2_legacy_supervisor_grants
 WHERE user_id=a AND active AND revoked_at IS NULL)) THEN RETURN jsonb_build_object('status','not_found'); END IF;
 RETURN jsonb_build_object('escalation_id',e.id,'case_id',e.case_id,'case_version',e.case_version,
 'status',e.status,'provenance',e.provenance,'source_digest',e.source_digest,'observed_digest',e.observed_digest,
 'reviewer_id',e.reviewer_id,'reason',e.reason,'supervisor_id',e.supervisor_id,'supervisor_reason',e.supervisor_reason);
END $$;

CREATE FUNCTION public.registry_supervise_legacy_case_v2(p_request_id uuid,p_escalation_id uuid,p_reason text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path='' AS $$
DECLARE a uuid; e registry_private.v2_legacy_escalations%ROWTYPE; c registry_private.identity_review_cases%ROWTYPE;
 f public.duplicate_flags%ROWTYPE; d text; o jsonb; obs text; st text; r text:=btrim(p_reason); cid uuid;
BEGIN
 a:=registry_private.v2_actor(true);
 PERFORM 1 FROM registry_private.v2_legacy_supervisor_grants WHERE user_id=a AND active AND revoked_at IS NULL FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Legacy supervisor capability required' USING ERRCODE='42501'; END IF;
 PERFORM registry_private.v2_lock();
 IF p_escalation_id IS NULL OR r IS NULL OR length(r) NOT BETWEEN 12 AND 500 THEN RAISE EXCEPTION 'Invalid supervision request' USING ERRCODE='22023'; END IF;
 d:=registry_private.v2_digest(jsonb_build_object('op','legacy_supervise','escalation',p_escalation_id,'reason',r));
 o:=registry_private.v2_replay(a,p_request_id,d); IF o IS NOT NULL THEN RETURN o; END IF;
 SELECT case_id INTO cid FROM registry_private.v2_legacy_escalations WHERE id=p_escalation_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Escalation unavailable' USING ERRCODE='22023'; END IF;
 SELECT * INTO c FROM registry_private.identity_review_cases WHERE id=cid FOR UPDATE;
 SELECT * INTO e FROM registry_private.v2_legacy_escalations WHERE id=p_escalation_id FOR UPDATE;
 IF c.submitted_by=a OR e.reviewer_id=a THEN RAISE EXCEPTION 'Independent supervisor required' USING ERRCODE='42501'; END IF;
 IF e.status<>'awaiting_supervisor' THEN RAISE EXCEPTION 'Escalation no longer awaiting supervision' USING ERRCODE='22023'; END IF;
 SELECT * INTO f FROM public.duplicate_flags WHERE id=c.legacy_flag_id FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Legacy source unavailable' USING ERRCODE='22023'; END IF;
 obs:=registry_private.v2_digest(to_jsonb(f));
 st:=CASE WHEN c.status NOT IN ('pending','referred') OR c.version<>e.case_version OR obs<>e.observed_digest THEN 'stale' ELSE 'supervised_hold' END;
 UPDATE registry_private.v2_legacy_escalations SET status=st,supervisor_id=a,supervisor_reason=r,decided_at=clock_timestamp() WHERE id=e.id;
 INSERT INTO registry_private.v2_legacy_escalation_events(escalation_id,actor_id,request_id,event_type,flag_digest,case_version)
 VALUES(e.id,a,p_request_id,st,obs,c.version);
 -- No case/flag/member/assignment write. Supervision is an explicit hold,
 -- NOT evidence of historical independence or permission to create/merge.
 RETURN registry_private.v2_record(a,p_request_id,d,jsonb_build_object('status',st,'escalation_id',e.id,'case_id',c.id,'version',c.version));
END $$;

REVOKE ALL ON FUNCTION public.registry_escalate_legacy_case_v2(uuid,uuid,integer,text),
 public.registry_get_legacy_escalation_v2(uuid),public.registry_supervise_legacy_case_v2(uuid,uuid,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.registry_escalate_legacy_case_v2(uuid,uuid,integer,text),
 public.registry_get_legacy_escalation_v2(uuid),public.registry_supervise_legacy_case_v2(uuid,uuid,text) TO authenticated;

-- Ordered tranche 7: Trusted CSV manifest and recovery
DO $prerequisite$ BEGIN
 IF to_regclass('registry_private.v2_legacy_supervisor_grants') IS NULL THEN RAISE EXCEPTION 'Operational tranche prerequisite failed'; END IF;
END $prerequisite$;
CREATE TABLE registry_private.v2_csv_manifests (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 batch_id uuid NOT NULL UNIQUE REFERENCES public.import_batches(id) ON DELETE RESTRICT,
 file_sha256 text NOT NULL UNIQUE CHECK(file_sha256 ~ '^[0-9a-f]{64}$'),
 file_name text NOT NULL CHECK(length(file_name) BETWEEN 1 AND 240),
 byte_count integer NOT NULL CHECK(byte_count BETWEEN 1 AND 2097152),
 row_count integer NOT NULL CHECK(row_count BETWEEN 1 AND 3000),
 parser_version text NOT NULL CHECK(parser_version='lmr-application-csv-v1'),
 original_owner uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
 created_at timestamptz NOT NULL DEFAULT clock_timestamp()
);
CREATE TABLE registry_private.v2_csv_manifest_rows(
 manifest_id uuid NOT NULL REFERENCES registry_private.v2_csv_manifests(id) ON DELETE RESTRICT,
 row_number integer NOT NULL CHECK(row_number BETWEEN 1 AND 3000),
 payload jsonb NOT NULL CHECK(jsonb_typeof(payload)='object' AND octet_length(payload::text)<=16384),
 payload_digest text NOT NULL CHECK(payload_digest ~ '^[0-9a-f]{64}$'),
 PRIMARY KEY(manifest_id,row_number)
);
-- Separate capability; legacy supervisors do not gain batch authority.
CREATE TABLE registry_private.v2_batch_supervisor_grants(
 user_id uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE RESTRICT,
 granted_by uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
 granted_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 active boolean NOT NULL DEFAULT true,
 revoked_at timestamptz,
 CHECK(user_id<>granted_by),
 CHECK((active AND revoked_at IS NULL) OR (NOT active AND revoked_at IS NOT NULL))
);
ALTER TABLE registry_private.v2_batch_supervisor_grants ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON registry_private.v2_batch_supervisor_grants FROM PUBLIC,anon,authenticated,service_role;
CREATE TABLE registry_private.v2_batch_recovery(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 manifest_id uuid NOT NULL REFERENCES registry_private.v2_csv_manifests(id) ON DELETE RESTRICT,
 old_owner uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
 new_owner uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
 requester uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
 reason text NOT NULL CHECK(length(btrim(reason)) BETWEEN 12 AND 500),
 status text NOT NULL DEFAULT 'pending' CHECK(status IN ('pending','transferred','stale')),
 supervisor uuid REFERENCES auth.users(id) ON DELETE RESTRICT,
 decided_at timestamptz,
 decision_reason text CHECK(length(btrim(decision_reason)) BETWEEN 12 AND 500),
 created_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 CHECK(old_owner<>new_owner AND requester NOT IN(old_owner,new_owner)),
 CHECK(supervisor IS NULL OR supervisor NOT IN(old_owner,new_owner,requester)),
 CHECK((status='pending' AND supervisor IS NULL AND decided_at IS NULL AND decision_reason IS NULL)
 OR (status<>'pending' AND supervisor IS NOT NULL AND decided_at IS NOT NULL AND decision_reason IS NOT NULL))
);
CREATE UNIQUE INDEX v2_recovery_pending ON registry_private.v2_batch_recovery(manifest_id) WHERE status='pending';
CREATE TABLE registry_private.v2_batch_recovery_events(
 seq bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 recovery_id uuid NOT NULL REFERENCES registry_private.v2_batch_recovery(id) ON DELETE RESTRICT,
 actor_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
 request_id uuid NOT NULL,
 event_type text NOT NULL CHECK(event_type IN ('requested','transferred','stale')),
 recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 UNIQUE(actor_id,request_id)
);
DO $$ DECLARE t regclass; BEGIN
 FOREACH t IN ARRAY ARRAY['registry_private.v2_csv_manifests'::regclass,'registry_private.v2_csv_manifest_rows'::regclass,
 'registry_private.v2_batch_recovery'::regclass,'registry_private.v2_batch_recovery_events'::regclass] LOOP
 EXECUTE format('ALTER TABLE %s ENABLE ROW LEVEL SECURITY',t);
 EXECUTE format('REVOKE ALL ON %s FROM PUBLIC,anon,authenticated,service_role',t);
 EXECUTE format('CREATE TRIGGER v2_no_truncate BEFORE TRUNCATE ON %s FOR EACH STATEMENT EXECUTE FUNCTION registry_private.v2_forbid_destructive()',t);
 EXECUTE format('CREATE TRIGGER v2_no_delete BEFORE DELETE ON %s FOR EACH ROW EXECUTE FUNCTION registry_private.v2_forbid_destructive()',t);
 IF t<>'registry_private.v2_batch_recovery'::regclass THEN
 EXECUTE format('CREATE TRIGGER v2_no_update BEFORE UPDATE ON %s FOR EACH ROW EXECUTE FUNCTION registry_private.v2_forbid_destructive()',t);
 END IF;
 END LOOP;
END $$;
-- Bounded advisory contention. Keep serialization and READ COMMITTED.
-- No unlocked fallback. SQLSTATE 55P03 means retry the identical request.
CREATE OR REPLACE FUNCTION registry_private.v2_lock() RETURNS void
LANGUAGE plpgsql VOLATILE SET search_path='' AS $$
DECLARE deadline timestamptz:=clock_timestamp()+interval '2 seconds';
BEGIN
 IF current_setting('transaction_isolation')<>'read committed'
 THEN RAISE EXCEPTION 'Unsupported isolation level' USING ERRCODE='25001'; END IF;
 LOOP
  IF pg_catalog.pg_try_advisory_xact_lock(7340385920261201::bigint) THEN RETURN; END IF;
  IF clock_timestamp()>=deadline THEN RAISE EXCEPTION 'Registry busy; retry identical request' USING ERRCODE='55P03'; END IF;
  PERFORM pg_catalog.pg_sleep(0.05);
 END LOOP;
END $$;
-- Preserve previous row ledger/core, remove the old browser-accessible path.
ALTER FUNCTION public.registry_submit_batch_v2(uuid,text,text,integer,jsonb) SET SCHEMA registry_private;
ALTER FUNCTION registry_private.registry_submit_batch_v2(uuid,text,text,integer,jsonb) RENAME TO v2_manifest_batch_core;
REVOKE ALL ON FUNCTION registry_private.v2_manifest_batch_core(uuid,text,text,integer,jsonb) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION public.registry_submit_batch_v2(p_request_id uuid,p_file_hash text,p_file_name text,p_row_count integer,p_rows jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path='' AS $$
BEGIN
 PERFORM registry_private.v2_actor();
 RAISE EXCEPTION 'Trusted CSV manifest required; raw row submission disabled' USING ERRCODE='42501';
END $$;
CREATE FUNCTION public.registry_submit_manifest_chunk_v2(p_request_id uuid,p_manifest_id uuid,p_row_numbers integer[]) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path='' SET lock_timeout='3s' AS $$
DECLARE a uuid; m registry_private.v2_csv_manifests%ROWTYPE; d text; o jsonb; rows jsonb; ord integer[];
BEGIN
 a:=registry_private.v2_actor(); PERFORM registry_private.v2_lock();
 IF p_manifest_id IS NULL OR p_row_numbers IS NULL OR cardinality(p_row_numbers) NOT BETWEEN 1 AND 100
 OR array_ndims(p_row_numbers)<>1 OR array_position(p_row_numbers,NULL) IS NOT NULL
 THEN RAISE EXCEPTION 'Chunk requires 1 to 100 source ordinals' USING ERRCODE='22023'; END IF;
 SELECT array_agg(DISTINCT x ORDER BY x) INTO ord FROM unnest(p_row_numbers) x;
 IF cardinality(ord)<>cardinality(p_row_numbers) THEN RAISE EXCEPTION 'Duplicate ordinals' USING ERRCODE='22023'; END IF;
 SELECT * INTO m FROM registry_private.v2_csv_manifests WHERE id=p_manifest_id;
 IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM registry_private.v2_import_owners WHERE batch_id=m.batch_id AND actor_id=a)
 THEN RAISE EXCEPTION 'Manifest unavailable' USING ERRCODE='42501'; END IF;
 IF EXISTS(SELECT 1 FROM unnest(ord) x WHERE x NOT BETWEEN 1 AND m.row_count)
 THEN RAISE EXCEPTION 'Ordinal outside manifest' USING ERRCODE='22023'; END IF;
 d:=registry_private.v2_digest(jsonb_build_object('op','manifest_chunk','manifest',m.id,'ordinals',to_jsonb(ord)));
 o:=registry_private.v2_replay(a,p_request_id,d); IF o IS NOT NULL THEN RETURN o; END IF;
 SELECT jsonb_agg(jsonb_build_object('row_number',r.row_number,'data',r.payload) ORDER BY r.row_number)
 INTO rows FROM registry_private.v2_csv_manifest_rows r WHERE r.manifest_id=m.id AND r.row_number=ANY(ord);
 IF jsonb_array_length(rows) IS DISTINCT FROM cardinality(ord) THEN RAISE EXCEPTION 'Manifest rows incomplete'; END IF;
 o:=registry_private.v2_manifest_batch_core(gen_random_uuid(),m.file_sha256,m.file_name,m.row_count,rows);
 RETURN registry_private.v2_record(a,p_request_id,d,o||jsonb_build_object('manifest_id',m.id));
END $$;
CREATE FUNCTION public.registry_get_manifest_v2(p_manifest_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path='' AS $$
DECLARE a uuid; m registry_private.v2_csv_manifests%ROWTYPE;
BEGIN
 a:=registry_private.v2_actor();
 SELECT * INTO m FROM registry_private.v2_csv_manifests WHERE id=p_manifest_id;
 IF NOT FOUND OR NOT EXISTS(SELECT 1 FROM registry_private.v2_import_owners WHERE batch_id=m.batch_id AND actor_id=a)
 THEN RETURN jsonb_build_object('status','not_found'); END IF;
 RETURN jsonb_build_object('status','found','manifest_id',m.id,'file_name',m.file_name,'file_sha256',m.file_sha256,
 'row_count',m.row_count,'summary',registry_private.v2_batch_summary(m.batch_id));
END $$;
-- Recovery limited to incomplete manifests whose owner lost Registry access.
-- Requires independent reviewer request and separate active supervisor.
CREATE FUNCTION public.registry_request_batch_recovery_v2(p_request_id uuid,p_manifest_id uuid,p_new_owner uuid,p_reason text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path='' SET lock_timeout='3s' AS $$
DECLARE a uuid; m registry_private.v2_csv_manifests%ROWTYPE; old uuid; r uuid; d text; o jsonb; v_reason text:=btrim(p_reason);
BEGIN
 a:=registry_private.v2_actor(true); PERFORM registry_private.v2_lock();
 IF p_manifest_id IS NULL OR p_new_owner IS NULL OR p_new_owner=a OR v_reason IS NULL OR length(v_reason) NOT BETWEEN 12 AND 500
 THEN RAISE EXCEPTION 'Invalid recovery request' USING ERRCODE='22023'; END IF;
 d:=registry_private.v2_digest(jsonb_build_object('op','batch_recovery_request','manifest',p_manifest_id,'new_owner',p_new_owner,'reason',v_reason));
 o:=registry_private.v2_replay(a,p_request_id,d); IF o IS NOT NULL THEN RETURN o; END IF;
 SELECT * INTO m FROM registry_private.v2_csv_manifests WHERE id=p_manifest_id;
 IF NOT FOUND THEN RAISE EXCEPTION 'Manifest unavailable' USING ERRCODE='22023'; END IF;
 SELECT actor_id INTO old FROM registry_private.v2_import_owners WHERE batch_id=m.batch_id FOR UPDATE;
 IF old IS NULL OR old IN(a,p_new_owner) OR EXISTS(SELECT 1 FROM registry_private.registration_administrators WHERE user_id=old AND active AND revoked_at IS NULL)
 THEN RAISE EXCEPTION 'Recovery requires inactive owner and independent reviewer' USING ERRCODE='42501'; END IF;
 IF NOT EXISTS(SELECT 1 FROM registry_private.registration_administrators WHERE user_id=p_new_owner AND active AND revoked_at IS NULL)
 OR NOT EXISTS(SELECT 1 FROM public.import_batches WHERE id=m.batch_id AND status='processing')
 THEN RAISE EXCEPTION 'Incomplete batch and active replacement required' USING ERRCODE='22023'; END IF;
 INSERT INTO registry_private.v2_batch_recovery(manifest_id,old_owner,new_owner,requester,reason)
 VALUES(m.id,old,p_new_owner,a,v_reason) RETURNING id INTO r;
 INSERT INTO registry_private.v2_batch_recovery_events(recovery_id,actor_id,request_id,event_type) VALUES(r,a,p_request_id,'requested');
 RETURN registry_private.v2_record(a,p_request_id,d,jsonb_build_object('status','pending','recovery_id',r));
END $$;
CREATE FUNCTION public.registry_approve_batch_recovery_v2(p_request_id uuid,p_recovery_id uuid,p_reason text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path='' SET lock_timeout='3s' AS $$
DECLARE a uuid; r registry_private.v2_batch_recovery%ROWTYPE; m registry_private.v2_csv_manifests%ROWTYPE;
 old uuid; d text; o jsonb; st text; v_reason text:=btrim(p_reason); old_active boolean; new_active boolean;
BEGIN
 a:=registry_private.v2_actor(true);
 PERFORM 1 FROM registry_private.v2_batch_supervisor_grants WHERE user_id=a AND active AND revoked_at IS NULL FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Separate supervisor required' USING ERRCODE='42501'; END IF;
 PERFORM registry_private.v2_lock();
 IF p_recovery_id IS NULL OR v_reason IS NULL OR length(v_reason) NOT BETWEEN 12 AND 500 THEN RAISE EXCEPTION 'Invalid recovery approval' USING ERRCODE='22023'; END IF;
 d:=registry_private.v2_digest(jsonb_build_object('op','batch_recovery_approval','recovery',p_recovery_id,'reason',v_reason));
 o:=registry_private.v2_replay(a,p_request_id,d); IF o IS NOT NULL THEN RETURN o; END IF;
 SELECT * INTO r FROM registry_private.v2_batch_recovery WHERE id=p_recovery_id FOR UPDATE;
 IF NOT FOUND OR r.status<>'pending' THEN RAISE EXCEPTION 'Recovery unavailable' USING ERRCODE='22023'; END IF;
 IF a IN(r.old_owner,r.new_owner,r.requester) THEN RAISE EXCEPTION 'Independent supervisor required' USING ERRCODE='42501'; END IF;
 SELECT * INTO m FROM registry_private.v2_csv_manifests WHERE id=r.manifest_id;
 SELECT actor_id INTO old FROM registry_private.v2_import_owners WHERE batch_id=m.batch_id FOR UPDATE;
 -- Serialize against account activation/revocation; bounded row waits.
 PERFORM 1 FROM registry_private.registration_administrators WHERE user_id IN(r.old_owner,r.new_owner,r.requester) ORDER BY user_id FOR SHARE;
 PERFORM 1 FROM registry_private.identity_reviewer_grants WHERE user_id=r.requester FOR SHARE;
 old_active:=EXISTS(SELECT 1 FROM registry_private.registration_administrators WHERE user_id=r.old_owner AND active AND revoked_at IS NULL);
 new_active:=EXISTS(SELECT 1 FROM registry_private.registration_administrators WHERE user_id=r.new_owner AND active AND revoked_at IS NULL);
 st:='stale';
 IF old=r.old_owner AND NOT old_active AND new_active
 AND EXISTS(SELECT 1 FROM registry_private.registration_administrators WHERE user_id=r.requester AND active AND revoked_at IS NULL)
 AND EXISTS(SELECT 1 FROM registry_private.identity_reviewer_grants WHERE user_id=r.requester AND active AND revoked_at IS NULL)
 AND EXISTS(SELECT 1 FROM public.import_batches WHERE id=m.batch_id AND status='processing')
 AND (SELECT count(*) FROM registry_private.v2_csv_manifests x JOIN registry_private.v2_import_owners o ON o.batch_id=x.batch_id
 JOIN public.import_batches i ON i.id=x.batch_id WHERE o.actor_id=r.new_owner AND i.status<>'completed')<3 THEN
 UPDATE registry_private.v2_import_owners SET actor_id=r.new_owner WHERE batch_id=m.batch_id AND actor_id=r.old_owner;
 IF NOT FOUND THEN RAISE EXCEPTION 'Recovery owner changed'; END IF;
 st:='transferred';
 END IF;
 UPDATE registry_private.v2_batch_recovery SET status=st,supervisor=a,decided_at=clock_timestamp(),decision_reason=v_reason WHERE id=r.id;
 INSERT INTO registry_private.v2_batch_recovery_events(recovery_id,actor_id,request_id,event_type) VALUES(r.id,a,p_request_id,st);
 RETURN registry_private.v2_record(a,p_request_id,d,jsonb_build_object('status',st,'recovery_id',r.id,'manifest_id',m.id));
END $$;
REVOKE ALL ON FUNCTION registry_private.v2_lock() FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.registry_submit_batch_v2(uuid,text,text,integer,jsonb),
 public.registry_submit_manifest_chunk_v2(uuid,uuid,integer[]),public.registry_get_manifest_v2(uuid),
 public.registry_request_batch_recovery_v2(uuid,uuid,uuid,text),public.registry_approve_batch_recovery_v2(uuid,uuid,text)
 FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.registry_submit_batch_v2(uuid,text,text,integer,jsonb),
 public.registry_submit_manifest_chunk_v2(uuid,uuid,integer[]),public.registry_get_manifest_v2(uuid),
 public.registry_request_batch_recovery_v2(uuid,uuid,uuid,text),public.registry_approve_batch_recovery_v2(uuid,uuid,text) TO authenticated;

-- Ordered tranche 8: Application CSV bridge
DO $prerequisite$ BEGIN
 IF to_regclass('registry_private.v2_csv_manifests') IS NULL THEN RAISE EXCEPTION 'Operational tranche prerequisite failed'; END IF;
END $prerequisite$;
ALTER TABLE registry_private.v2_csv_manifests DROP CONSTRAINT v2_csv_manifests_parser_version_check;
ALTER TABLE registry_private.v2_csv_manifests ADD CONSTRAINT v2_csv_manifests_parser_version_check
 CHECK(parser_version='lmr-application-csv-v1');
CREATE FUNCTION registry_private.v2_issue_application_csv_manifest(p_owner uuid,p_file_name text,p_bytes bytea,p_rows jsonb) RETURNS uuid
LANGUAGE plpgsql VOLATILE SET search_path='' SET lock_timeout='3s' AS $$
DECLARE h text; n integer; b uuid; m uuid; existing registry_private.v2_csv_manifests%ROWTYPE; fname text:=btrim(p_file_name);
BEGIN
 PERFORM registry_private.v2_assert_release_active();
 IF p_owner IS NULL OR fname IS NULL OR length(fname) NOT BETWEEN 1 AND 240
 OR p_bytes IS NULL OR octet_length(p_bytes) NOT BETWEEN 1 AND 2097152
 OR p_rows IS NULL OR jsonb_typeof(p_rows)<>'array'
 THEN RAISE EXCEPTION 'Invalid manifest input' USING ERRCODE='22023'; END IF;
 n:=jsonb_array_length(p_rows);
 IF n NOT BETWEEN 1 AND 3000 OR EXISTS(SELECT 1 FROM jsonb_array_elements(p_rows) x
 WHERE jsonb_typeof(x)<>'object' OR octet_length(x::text)>16384)
 THEN RAISE EXCEPTION 'Manifest workload limit exceeded' USING ERRCODE='22023'; END IF;
 PERFORM 1 FROM registry_private.registration_administrators WHERE user_id=p_owner AND active AND revoked_at IS NULL FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Active owner required' USING ERRCODE='42501'; END IF;
 PERFORM registry_private.v2_lock();
 h:=encode(sha256(p_bytes),'hex');
 SELECT * INTO existing FROM registry_private.v2_csv_manifests WHERE file_sha256=h;
 IF FOUND THEN
  IF NOT EXISTS(SELECT 1 FROM registry_private.v2_import_owners WHERE batch_id=existing.batch_id AND actor_id=p_owner)
  THEN RAISE EXCEPTION 'Manifest unavailable' USING ERRCODE='42501'; END IF;
  IF existing.parser_version<>'lmr-application-csv-v1' OR existing.file_name<>fname OR existing.row_count<>n OR EXISTS(
   SELECT 1 FROM jsonb_array_elements(p_rows) WITH ORDINALITY e(x,i)
   LEFT JOIN registry_private.v2_csv_manifest_rows r ON r.manifest_id=existing.id AND r.row_number=e.i
   WHERE r.payload IS DISTINCT FROM e.x)
  THEN RAISE EXCEPTION 'Manifest parser or metadata conflict' USING ERRCODE='22023'; END IF;
  RETURN existing.id;
 END IF;
 IF EXISTS(SELECT 1 FROM public.import_batches WHERE file_hash=h)
 THEN RAISE EXCEPTION 'Historical file hash requires supervised reconciliation' USING ERRCODE='22023'; END IF;
 IF (SELECT count(*) FROM registry_private.v2_csv_manifests m JOIN registry_private.v2_import_owners o ON o.batch_id=m.batch_id
 JOIN public.import_batches i ON i.id=m.batch_id WHERE o.actor_id=p_owner AND i.status<>'completed')>=3
 THEN RAISE EXCEPTION 'Active manifest limit reached' USING ERRCODE='22023'; END IF;
 INSERT INTO public.import_batches(file_hash,file_name,row_count,unique_inserted,duplicates_routed,status)
 VALUES(h,fname,n,0,0,'processing') RETURNING id INTO b;
 INSERT INTO registry_private.v2_import_owners(batch_id,actor_id) VALUES(b,p_owner);
 INSERT INTO registry_private.v2_csv_manifests(batch_id,file_sha256,file_name,byte_count,row_count,parser_version,original_owner)
 VALUES(b,h,fname,octet_length(p_bytes),n,'lmr-application-csv-v1',p_owner) RETURNING id INTO m;
 INSERT INTO registry_private.v2_csv_manifest_rows(manifest_id,row_number,payload,payload_digest)
 SELECT m,i::integer,x,registry_private.v2_digest(x) FROM jsonb_array_elements(p_rows) WITH ORDINALITY e(x,i);
 RETURN m;
END $$;
REVOKE ALL ON FUNCTION registry_private.v2_issue_application_csv_manifest(uuid,text,bytea,jsonb) FROM PUBLIC,anon,authenticated,service_role;
-- Only the trusted application server is allowed to supply parsed rows.
-- Its authenticated user identity is verified through GoTrue before calling.
-- The private issuer independently locks and checks the active Registry grant.
CREATE FUNCTION public.registry_issue_application_csv_manifest_v2(
 p_actor uuid,p_file_name text,p_bytes_hex text,p_rows jsonb
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path='' SET lock_timeout='3s' AS $$
DECLARE m uuid; result jsonb;
BEGIN
 IF p_bytes_hex IS NULL OR length(p_bytes_hex) NOT BETWEEN 2 AND 4194304
 OR length(p_bytes_hex)%2<>0 OR p_bytes_hex !~ '^[0-9a-f]+$'
 THEN RAISE EXCEPTION 'Invalid CSV bytes' USING ERRCODE='22023'; END IF;
 m:=registry_private.v2_issue_application_csv_manifest(p_actor,p_file_name,decode(p_bytes_hex,'hex'),p_rows);
 SELECT jsonb_build_object('status','found','manifest_id',id,'row_count',row_count,'file_name',file_name)
 INTO result FROM registry_private.v2_csv_manifests WHERE id=m;
 RETURN result;
END $$;
CREATE FUNCTION public.registry_list_owned_manifests_v2() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path='' AS $$
DECLARE a uuid; result jsonb;
BEGIN
 a:=registry_private.v2_actor();
 SELECT coalesce(jsonb_agg(to_jsonb(q) ORDER BY q.created_at DESC,q.manifest_id),'[]'::jsonb) INTO result
 FROM (SELECT m.id AS manifest_id,m.file_name,m.row_count,m.created_at,
 registry_private.v2_batch_summary(m.batch_id) AS summary
 FROM registry_private.v2_csv_manifests m JOIN registry_private.v2_import_owners o ON o.batch_id=m.batch_id
 WHERE o.actor_id=a ORDER BY m.created_at DESC,m.id LIMIT 100) q;
 RETURN result;
END $$;
REVOKE ALL ON FUNCTION public.registry_issue_application_csv_manifest_v2(uuid,text,text,jsonb),
 public.registry_list_owned_manifests_v2() FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.registry_issue_application_csv_manifest_v2(uuid,text,text,jsonb) TO service_role;
GRANT EXECUTE ON FUNCTION public.registry_list_owned_manifests_v2() TO authenticated;

-- Ordered tranche 9: Application exception endpoints
DO $prerequisite$ BEGIN
 IF to_regclass('registry_private.v2_batch_recovery') IS NULL OR to_regclass('registry_private.v2_legacy_escalations') IS NULL THEN RAISE EXCEPTION 'Operational tranche prerequisite failed'; END IF;
END $prerequisite$;
CREATE FUNCTION public.registry_get_review_capabilities_v2() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path='' AS $$
DECLARE a uuid; reviewer boolean;
BEGIN
 a:=registry_private.v2_actor();
 reviewer:=registry_private.v2_can_review(a);
 RETURN jsonb_build_object('reviewer',reviewer,
 'legacy_supervisor',reviewer AND EXISTS(SELECT 1 FROM registry_private.v2_legacy_supervisor_grants WHERE user_id=a AND active AND revoked_at IS NULL),
 'batch_supervisor',reviewer AND EXISTS(SELECT 1 FROM registry_private.v2_batch_supervisor_grants WHERE user_id=a AND active AND revoked_at IS NULL));
END $$;
CREATE FUNCTION public.registry_list_legacy_escalations_v2(p_after uuid DEFAULT NULL,p_limit integer DEFAULT 50) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path='' AS $$
DECLARE a uuid; v_is_supervisor boolean; o jsonb;
BEGIN
 a:=registry_private.v2_actor(true);
 IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'Invalid page size' USING ERRCODE='22023'; END IF;
 v_is_supervisor:=EXISTS(SELECT 1 FROM registry_private.v2_legacy_supervisor_grants WHERE user_id=a AND active AND revoked_at IS NULL);
 SELECT coalesce(jsonb_agg(to_jsonb(q) ORDER BY q.escalation_id),'[]'::jsonb) INTO o FROM (
 SELECT e.id AS escalation_id,e.case_id,e.case_version,e.provenance,e.status,e.reason,e.opened_at,
 (v_is_supervisor AND a<>e.reviewer_id AND a<>c.submitted_by AND e.status='awaiting_supervisor') AS can_supervise
 FROM registry_private.v2_legacy_escalations e JOIN registry_private.identity_review_cases c ON c.id=e.case_id
 WHERE (e.reviewer_id=a OR (v_is_supervisor AND a<>c.submitted_by)) AND (p_after IS NULL OR e.id>p_after)
 ORDER BY e.id LIMIT p_limit) q;
 RETURN o;
END $$;
CREATE FUNCTION public.registry_list_recoverable_manifests_v2(p_after uuid DEFAULT NULL,p_limit integer DEFAULT 50) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path='' AS $$
DECLARE a uuid; o jsonb;
BEGIN
 a:=registry_private.v2_actor(true);
 IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'Invalid page size' USING ERRCODE='22023'; END IF;
 -- No file names, source-row payload, personal identifiers or documents.
 SELECT coalesce(jsonb_agg(to_jsonb(q) ORDER BY q.manifest_id),'[]'::jsonb) INTO o FROM (
 SELECT m.id AS manifest_id,m.row_count,registry_private.v2_batch_summary(m.batch_id) AS summary
 FROM registry_private.v2_csv_manifests m JOIN registry_private.v2_import_owners own ON own.batch_id=m.batch_id
 JOIN public.import_batches i ON i.id=m.batch_id
 WHERE i.status='processing' AND own.actor_id<>a AND (p_after IS NULL OR m.id>p_after)
 AND NOT EXISTS(SELECT 1 FROM registry_private.registration_administrators g WHERE g.user_id=own.actor_id AND g.active AND g.revoked_at IS NULL)
 AND NOT EXISTS(SELECT 1 FROM registry_private.v2_batch_recovery r WHERE r.manifest_id=m.id AND r.status='pending')
 ORDER BY m.id LIMIT p_limit) q;
 RETURN o;
END $$;
CREATE FUNCTION public.registry_list_batch_recoveries_v2(p_after uuid DEFAULT NULL,p_limit integer DEFAULT 50) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path='' AS $$
DECLARE a uuid; v_is_supervisor boolean; o jsonb;
BEGIN
 a:=registry_private.v2_actor(true);
 IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'Invalid page size' USING ERRCODE='22023'; END IF;
 v_is_supervisor:=EXISTS(SELECT 1 FROM registry_private.v2_batch_supervisor_grants WHERE user_id=a AND active AND revoked_at IS NULL);
 SELECT coalesce(jsonb_agg(to_jsonb(q) ORDER BY q.recovery_id),'[]'::jsonb) INTO o FROM (
 SELECT r.id AS recovery_id,r.manifest_id,r.status,r.reason,r.created_at,r.old_owner,r.new_owner,r.requester,
 (v_is_supervisor AND a NOT IN(r.old_owner,r.new_owner,r.requester) AND r.status='pending') AS can_approve
 FROM registry_private.v2_batch_recovery r
 WHERE (r.requester=a OR (v_is_supervisor AND a NOT IN(r.old_owner,r.new_owner)))
 AND (p_after IS NULL OR r.id>p_after)
 ORDER BY r.id LIMIT p_limit) q;
 RETURN o;
END $$;
REVOKE ALL ON FUNCTION public.registry_get_review_capabilities_v2(),
 public.registry_list_legacy_escalations_v2(uuid,integer),public.registry_list_recoverable_manifests_v2(uuid,integer),
 public.registry_list_batch_recoveries_v2(uuid,integer) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.registry_get_review_capabilities_v2(),
 public.registry_list_legacy_escalations_v2(uuid,integer),public.registry_list_recoverable_manifests_v2(uuid,integer),
 public.registry_list_batch_recoveries_v2(uuid,integer) TO authenticated;

-- Ordered tranche 10: Core policy parity
DO $guard$
BEGIN
 IF EXISTS(
  WITH expected(tablename,policyname,cmd) AS (VALUES
   ('import_batches','delete_import_batches','DELETE'),
   ('import_batches','insert_import_batches','INSERT'),
   ('import_batches','select_import_batches','SELECT'),
   ('import_batches','update_import_batches','UPDATE'),
   ('audit_logs','Allow admin log management','ALL'),
   ('audit_logs','admin_full_access_audit_logs','ALL'),
   ('duplicate_flags','Allow admin duplicate management','ALL'),
   ('duplicate_flags','admin_full_access_duplicate_flags','ALL')),
  observed AS (SELECT tablename::text,policyname::text,cmd FROM pg_policies
   WHERE schemaname='public' AND tablename IN ('import_batches','audit_logs','duplicate_flags'))
  SELECT * FROM ((SELECT * FROM expected EXCEPT SELECT * FROM observed)
   UNION ALL (SELECT * FROM observed EXCEPT SELECT * FROM expected)) delta
 ) THEN RAISE EXCEPTION 'Unexpected policy inventory; stop and review'; END IF;
END $guard$;
DO $repair$
DECLARE t text; p record; cols text; role_sql text;
BEGIN
 FOREACH t IN ARRAY ARRAY['import_batches','audit_logs','duplicate_flags'] LOOP
  FOR p IN SELECT policyname FROM pg_policies WHERE schemaname='public' AND tablename=t LOOP
   EXECUTE format('DROP POLICY %I ON public.%I',p.policyname,t);
  END LOOP;
  EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY',t);
  SELECT string_agg(quote_ident(attname),',' ORDER BY attnum) INTO cols
  FROM pg_attribute WHERE attrelid=format('public.%I',t)::regclass AND attnum>0 AND NOT attisdropped;
  FOREACH role_sql IN ARRAY ARRAY['PUBLIC','anon','authenticated'] LOOP
   EXECUTE format('REVOKE ALL PRIVILEGES ON TABLE public.%I FROM %s',t,role_sql);
   EXECUTE format('REVOKE ALL PRIVILEGES (%s) ON TABLE public.%I FROM %s',cols,t,role_sql);
  END LOOP;
  EXECUTE format('GRANT SELECT ON TABLE public.%I TO authenticated',t);
  EXECUTE format('CREATE POLICY rc1_v2_live_registry_read ON public.%I FOR SELECT TO authenticated USING ((SELECT public.registration_is_admin()))',t);
 END LOOP;
END $repair$;
DO $verify$
DECLARE t regclass; r text; p text;
BEGIN
 FOREACH t IN ARRAY ARRAY['public.import_batches'::regclass,'public.audit_logs'::regclass,'public.duplicate_flags'::regclass] LOOP
  FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
   FOREACH p IN ARRAY ARRAY['INSERT','UPDATE','DELETE','TRUNCATE','TRIGGER','REFERENCES'] LOOP
    IF has_table_privilege(r,t,p) THEN RAISE EXCEPTION 'Residual write privilege: % % %',t,r,p; END IF;
   END LOOP;
   FOREACH p IN ARRAY ARRAY['INSERT','UPDATE','REFERENCES'] LOOP
    IF has_any_column_privilege(r,t,p) THEN RAISE EXCEPTION 'Residual column privilege: % % %',t,r,p; END IF;
   END LOOP;
  END LOOP;
  IF has_any_column_privilege('anon',t,'SELECT') OR NOT has_table_privilege('authenticated',t,'SELECT')
  THEN RAISE EXCEPTION 'Read scope mismatch: %',t; END IF;
 END LOOP;
END $verify$;

-- Ordered tranche 11: Dependent privileges; verify integration conflicts before operationalization
DO $preflight$
BEGIN
 IF EXISTS (
  WITH expected(tablename,policyname,cmd) AS (VALUES
   ('certificate_downloads','registry_admin_certificate_downloads','ALL'),
   ('scanned_duplicates','registry_admin_scanned_duplicates','ALL'),
   ('renewal_review_items','renewal_review_admin_insert','INSERT'),
   ('renewal_review_items','renewal_review_admin_read','SELECT'),
   ('renewal_review_items','renewal_review_admin_update','UPDATE'),
   ('signatories','admin_full_access_signatories','ALL'),
   ('signatories','public_read_signatories','SELECT'),
   ('system_settings','rc1_prod_public_site_settings_select','SELECT'),
   ('system_settings','rc1_prod_registry_admin_settings_all','ALL')),
  observed AS (SELECT tablename::text,policyname::text,cmd FROM pg_policies WHERE schemaname='public' AND tablename IN ('certificate_downloads','scanned_duplicates','renewal_review_items','signatories','system_settings','name_correction_requests','public_reports'))
  SELECT * FROM ((SELECT * FROM expected EXCEPT SELECT * FROM observed)
   UNION ALL (SELECT * FROM observed EXCEPT SELECT * FROM expected)) delta
 ) THEN RAISE EXCEPTION 'Unexpected dependent policy inventory'; END IF;
END $preflight$;
-- Remove direct and column-level privileges, then regrant only the client
-- operations actually required by the restricted launch. Preserve service
-- operations needed by current HTTP handlers, but never destructive history.
DO $acl$
DECLARE t text; r text; cols text;
BEGIN
 FOREACH t IN ARRAY ARRAY['certificate_downloads','scanned_duplicates','renewal_review_items','signatories','system_settings','name_correction_requests','public_reports'] LOOP
  IF NOT EXISTS(SELECT 1 FROM pg_class c WHERE c.oid=format('public.%I',t)::regclass AND c.relkind='r' AND c.relrowsecurity) THEN
   RAISE EXCEPTION 'Expected RLS-enabled base table: %',t;
  END IF;
  SELECT string_agg(quote_ident(attname),',' ORDER BY attnum) INTO cols FROM pg_attribute
   WHERE attrelid=format('public.%I',t)::regclass AND attnum>0 AND NOT attisdropped;
  FOREACH r IN ARRAY ARRAY['PUBLIC','anon','authenticated'] LOOP
   EXECUTE format('REVOKE ALL PRIVILEGES ON TABLE public.%I FROM %s',t,r);
   EXECUTE format('REVOKE ALL PRIVILEGES (%s) ON TABLE public.%I FROM %s',cols,t,r);
  END LOOP;
  EXECUTE format('REVOKE TRUNCATE,TRIGGER,REFERENCES,MAINTAIN ON TABLE public.%I FROM service_role',t);
  EXECUTE format('REVOKE REFERENCES (%s) ON TABLE public.%I FROM service_role',cols,t);
 END LOOP;
END $acl$;

DROP POLICY registry_admin_certificate_downloads ON public.certificate_downloads;
CREATE POLICY v2_certificate_history_read ON public.certificate_downloads FOR SELECT TO authenticated
 USING ((SELECT public.registration_is_admin()));
GRANT SELECT ON public.certificate_downloads TO authenticated;
-- The existing certificate allocator is invoker-security, needs these grants.
REVOKE ALL ON public.certificate_downloads FROM service_role;
GRANT SELECT,INSERT,UPDATE ON public.certificate_downloads TO service_role;

DROP POLICY registry_admin_scanned_duplicates ON public.scanned_duplicates;
CREATE POLICY v2_scanned_history_read ON public.scanned_duplicates FOR SELECT TO authenticated
 USING ((SELECT public.registration_is_admin()));
GRANT SELECT ON public.scanned_duplicates TO authenticated;
REVOKE ALL ON public.scanned_duplicates FROM service_role;
GRANT SELECT ON public.scanned_duplicates TO service_role;

DROP POLICY renewal_review_admin_read ON public.renewal_review_items;
DROP POLICY renewal_review_admin_insert ON public.renewal_review_items;
DROP POLICY renewal_review_admin_update ON public.renewal_review_items;
CREATE POLICY v2_renewal_exception_read ON public.renewal_review_items FOR SELECT TO authenticated
 USING ((SELECT public.registration_is_admin()));
CREATE POLICY v2_renewal_exception_insert ON public.renewal_review_items FOR INSERT TO authenticated
 WITH CHECK ((SELECT public.registration_is_admin()) AND created_by=(SELECT auth.uid()) AND status='open'
  AND resolution IS NULL AND resolution_notes IS NULL AND resolved_by IS NULL AND resolved_at IS NULL);
CREATE POLICY v2_renewal_exception_update ON public.renewal_review_items FOR UPDATE TO authenticated
 USING ((SELECT public.registration_is_admin()) AND status='open')
 WITH CHECK ((SELECT public.registration_is_admin()) AND status IN ('resolved','dismissed')
  AND resolved_by=(SELECT auth.uid()) AND resolved_at IS NOT NULL AND resolution IS NOT NULL
  AND length(btrim(coalesce(resolution_notes,'')))>=10);
GRANT SELECT ON public.renewal_review_items TO authenticated;
GRANT INSERT(submission_id,source_filename,source_position,first_name,last_name,parish,ministry,reason,candidates,created_by)
 ON public.renewal_review_items TO authenticated;
GRANT UPDATE(status,resolution,resolution_notes,resolved_by,resolved_at) ON public.renewal_review_items TO authenticated;
REVOKE DELETE ON public.renewal_review_items FROM service_role;
-- No new identity adjudication capability; this is an administrative renewal
-- exception ledger only. Existing immutability trigger must remain installed.

DROP POLICY admin_full_access_signatories ON public.signatories;
CREATE POLICY v2_signatories_admin_all ON public.signatories FOR ALL TO authenticated
 USING ((SELECT public.registration_is_admin())) WITH CHECK ((SELECT public.registration_is_admin()));
-- Existing public signatory read and key-restricted public settings policies
-- deliberately retained; current certificate editor still uses CRUD.
GRANT SELECT ON public.signatories,public.system_settings TO anon;
GRANT SELECT,INSERT,UPDATE,DELETE ON public.signatories,public.system_settings TO authenticated;
-- Public reports/corrections use the server-only path. No browser grants.
REVOKE DELETE ON public.name_correction_requests,public.public_reports FROM service_role;

-- Disable only the observed obsolete terminal duplicate operations. Preserve
-- definitions/dependencies for forensic review; never drop them or re-enable
-- a legacy identity path after v2 admits a valid identical-name record.
REVOKE ALL ON FUNCTION public.create_separate_member_from_flag(uuid) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.merge_duplicate_members(uuid,uuid[],text[]) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.merge_incoming_duplicate(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.resolve_scanned_duplicate_merge(uuid) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.resolve_scanned_duplicate_separate(uuid) FROM PUBLIC,anon,authenticated,service_role;

DO $verify$
DECLARE t text; r text; p text; f text;
BEGIN
 FOREACH t IN ARRAY ARRAY['certificate_downloads','scanned_duplicates','renewal_review_items','signatories','system_settings','name_correction_requests','public_reports'] LOOP
  FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
   FOREACH p IN ARRAY ARRAY['TRUNCATE','TRIGGER','REFERENCES','MAINTAIN'] LOOP
    IF has_table_privilege(r,format('public.%I',t),p) THEN RAISE EXCEPTION 'Residual table privilege: % % %',t,r,p; END IF;
   END LOOP;
   IF has_any_column_privilege(r,format('public.%I',t),'REFERENCES') THEN RAISE EXCEPTION 'Residual column references: % %',t,r; END IF;
  END LOOP;
 END LOOP;
 FOREACH t IN ARRAY ARRAY['certificate_downloads','scanned_duplicates','name_correction_requests','public_reports'] LOOP
  FOREACH r IN ARRAY ARRAY['anon','authenticated'] LOOP
   FOREACH p IN ARRAY ARRAY['INSERT','UPDATE','DELETE'] LOOP
    IF has_table_privilege(r,format('public.%I',t),p) THEN RAISE EXCEPTION 'Residual write privilege: % % %',t,r,p; END IF;
   END LOOP;
   IF has_any_column_privilege(r,format('public.%I',t),'INSERT') OR has_any_column_privilege(r,format('public.%I',t),'UPDATE') THEN
    RAISE EXCEPTION 'Residual column write: % %',t,r;
   END IF;
  END LOOP;
 END LOOP;
 FOREACH f IN ARRAY ARRAY['public.create_separate_member_from_flag(uuid)','public.merge_duplicate_members(uuid,uuid[],text[])','public.merge_incoming_duplicate(uuid,uuid)','public.resolve_scanned_duplicate_merge(uuid)','public.resolve_scanned_duplicate_separate(uuid)'] LOOP
  FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
   IF has_function_privilege(r,f,'EXECUTE') THEN RAISE EXCEPTION 'Legacy execute remains: % %',f,r; END IF;
  END LOOP;
 END LOOP;
 IF has_column_privilege('authenticated','public.renewal_review_items','first_name','UPDATE')
 OR NOT has_column_privilege('authenticated','public.renewal_review_items','resolution_notes','UPDATE')
 OR has_any_column_privilege('anon','public.name_correction_requests','SELECT')
 OR has_any_column_privilege('authenticated','public.public_reports','SELECT')
 THEN RAISE EXCEPTION 'Unexpected exception or report access'; END IF;
END $verify$;

-- Ordered tranche 12: Inclusive Manila annual validity, exact batch letter and stale-date rejection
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

-- Ordered tranche 13: Restricted annual renewal history privileges and immutable browser evidence paths
DO $preflight$
BEGIN
 IF EXISTS (
  WITH expected(s,t,p,c) AS (VALUES
    ('public','recommendation_renewal_batches','pr55_active_admin_read_renewal_batches','SELECT'),
    ('public','recommendation_renewal_memberships','pr55_active_admin_read_renewal_memberships','SELECT'),
    ('storage','objects','pr55_admin_documents_read','SELECT'),
    ('storage','objects','pr55_admin_documents_insert','INSERT'),
    ('storage','objects','pr55_admin_documents_update','UPDATE'),
    ('storage','objects','pr55_admin_documents_delete','DELETE')),
  observed AS (SELECT schemaname::text,tablename::text,policyname::text,cmd FROM pg_policies
   WHERE (schemaname='public' AND tablename IN ('recommendation_renewal_batches','recommendation_renewal_memberships'))
   OR (schemaname='storage' AND tablename='objects' AND (qual LIKE '%member-documents%' OR with_check LIKE '%member-documents%')))
  SELECT * FROM ((SELECT * FROM expected EXCEPT SELECT * FROM observed)
    UNION ALL (SELECT * FROM observed EXCEPT SELECT * FROM expected)) delta
 ) THEN RAISE EXCEPTION 'Unexpected renewal or member-documents policy inventory'; END IF;
END $preflight$;

-- Renewal history can be appended only through existing authorized definer RPC.
-- Preserve service read for controlled server operations; no client/service direct writes.
DO $acl$
DECLARE t text; r text; cols text;
BEGIN
 FOREACH t IN ARRAY ARRAY['recommendation_renewal_batches','recommendation_renewal_memberships'] LOOP
  IF NOT EXISTS(SELECT 1 FROM pg_class WHERE oid=format('public.%I',t)::regclass AND relrowsecurity)
  THEN RAISE EXCEPTION 'Expected RLS-enabled history table: %',t; END IF;
  SELECT string_agg(quote_ident(attname),',' ORDER BY attnum) INTO cols FROM pg_attribute
   WHERE attrelid=format('public.%I',t)::regclass AND attnum>0 AND NOT attisdropped;
  FOREACH r IN ARRAY ARRAY['PUBLIC','anon','authenticated','service_role'] LOOP
   EXECUTE format('REVOKE ALL PRIVILEGES ON TABLE public.%I FROM %s',t,r);
   EXECUTE format('REVOKE ALL PRIVILEGES (%s) ON TABLE public.%I FROM %s',cols,t,r);
  END LOOP;
  EXECUTE format('GRANT SELECT ON TABLE public.%I TO authenticated,service_role',t);
 END LOOP;
END $acl$;

-- Existing admin-only read stays intact. Browser uploads are insert-only,
-- scoped to independent letters or the exact batch folder; no replacement/deletion.
DROP POLICY pr55_admin_documents_insert ON storage.objects;
DROP POLICY pr55_admin_documents_update ON storage.objects;
DROP POLICY pr55_admin_documents_delete ON storage.objects;
CREATE POLICY v2_member_documents_insert ON storage.objects FOR INSERT TO authenticated
 WITH CHECK (bucket_id='member-documents' AND (SELECT public.registration_is_admin())
   AND (name ~ '^attachments/[a-f0-9-]{36}\.(pdf|png|jpg)$'
     OR name ~ '^batch-renewals/[a-f0-9-]{36}/recommendation-letter\.(pdf|png|jpg|jpeg|webp)$'));

DO $verify$
DECLARE t text; r text; p text;
BEGIN
 FOREACH t IN ARRAY ARRAY['recommendation_renewal_batches','recommendation_renewal_memberships'] LOOP
  FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
   FOREACH p IN ARRAY ARRAY['INSERT','UPDATE','DELETE','TRUNCATE','TRIGGER','REFERENCES','MAINTAIN'] LOOP
    IF has_table_privilege(r,format('public.%I',t),p) THEN RAISE EXCEPTION 'Residual renewal-history privilege: % % %',t,r,p; END IF;
   END LOOP;
   FOREACH p IN ARRAY ARRAY['INSERT','UPDATE','REFERENCES'] LOOP
    IF has_any_column_privilege(r,format('public.%I',t),p) THEN RAISE EXCEPTION 'Residual renewal-history column privilege: % % %',t,r,p; END IF;
   END LOOP;
  END LOOP;
  IF has_any_column_privilege('anon',format('public.%I',t),'SELECT') OR NOT has_table_privilege('authenticated',format('public.%I',t),'SELECT')
  THEN RAISE EXCEPTION 'Unexpected history read scope: %',t; END IF;
 END LOOP;
END $verify$;
NOTIFY pgrst, 'reload schema';

-- Ordered tranche 14: Three-account launch scope and owner-only fixture transfer; not a live grant change
DO $prerequisite$ BEGIN
 IF to_regclass('registry_private.v2_batch_supervisor_grants') IS NULL OR to_regclass('public.fs_staff_grants') IS NULL THEN RAISE EXCEPTION 'Operational tranche prerequisite failed'; END IF;
END $prerequisite$;
CREATE TABLE registry_private.v2_launch_staff_appointments(
 singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton),
 registry_actor uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
 cowl_actor uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
 curia_actor uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
 authorization_reference text NOT NULL CHECK(length(btrim(authorization_reference)) BETWEEN 12 AND 500),
 recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 CHECK(registry_actor<>curia_actor AND registry_actor<>cowl_actor AND cowl_actor<>curia_actor)
);
ALTER TABLE registry_private.v2_launch_staff_appointments ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON registry_private.v2_launch_staff_appointments FROM PUBLIC,anon,authenticated,service_role;
-- Initial binding is owner-only; no names, emails or guessed UUIDs in source.
-- Fail closed if existing grants differ, rather than silently revoking anyone.
CREATE FUNCTION public.staff_access_launch_roster_v1() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE actor uuid:=auth.uid(); a registry_private.v2_launch_staff_appointments%ROWTYPE; o jsonb;
BEGIN
 IF NOT registry_private.v2_release_ready() THEN RAISE EXCEPTION 'Restricted release not active' USING ERRCODE='42501'; END IF;
 SELECT * INTO a FROM registry_private.v2_launch_staff_appointments WHERE singleton;
 IF NOT FOUND OR actor IS NULL OR actor<>a.registry_actor OR NOT EXISTS(
   SELECT 1 FROM registry_private.registration_administrators WHERE user_id=actor AND active AND revoked_at IS NULL)
 THEN RAISE EXCEPTION 'Approved Registry administrator required' USING ERRCODE='42501'; END IF;
 IF (SELECT count(*) FROM auth.users u WHERE u.id IN(a.registry_actor,a.cowl_actor,a.curia_actor) AND u.email IS NOT NULL AND btrim(u.email)<>'' AND u.email_confirmed_at IS NOT NULL AND NOT coalesce(u.is_anonymous,false) AND (u.banned_until IS NULL OR u.banned_until<=now()))<>3
 OR (SELECT count(*) FROM registry_private.registration_administrators WHERE active AND revoked_at IS NULL)<>1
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
REVOKE ALL ON FUNCTION public.staff_access_launch_roster_v1() FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.staff_access_launch_roster_v1() TO authenticated;

-- Explicit initial appointment binding. Owner-only, immutable through API
-- roles, and no account creation, grants, revocations or role inference.
CREATE FUNCTION registry_private.v2_launch_binding_preflight(
 p_registry uuid,p_cowl uuid,p_curia uuid
) RETURNS jsonb LANGUAGE sql STABLE SET search_path='' AS $$
 SELECT jsonb_build_object(
  'distinct_accounts',p_registry IS NOT NULL AND p_cowl IS NOT NULL AND p_curia IS NOT NULL AND p_registry<>p_curia AND p_registry<>p_cowl AND p_cowl<>p_curia,
  'accounts_eligible',(SELECT count(*)=3 FROM auth.users u WHERE u.id IN(p_registry,p_cowl,p_curia)
   AND u.email IS NOT NULL AND btrim(u.email)<>'' AND u.email_confirmed_at IS NOT NULL
   AND NOT coalesce(u.is_anonymous,false) AND (u.banned_until IS NULL OR u.banned_until<=now())),
  'registry_grants_match',(SELECT count(*)=1 FROM registry_private.registration_administrators WHERE active AND revoked_at IS NULL)
   AND EXISTS(SELECT 1 FROM registry_private.registration_administrators WHERE user_id=p_registry AND active AND revoked_at IS NULL),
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
CREATE FUNCTION registry_private.v2_bind_launch_staff(
 p_registry uuid,p_cowl uuid,p_curia uuid,p_authorization_reference text
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SET search_path='' SET lock_timeout='3s' AS $$
DECLARE checks jsonb; existing registry_private.v2_launch_staff_appointments%ROWTYPE;
BEGIN
 IF current_user <> 'postgres' OR current_setting('lmr.release_target_fingerprint',true) IS DISTINCT FROM
   (SELECT encode(sha256(convert_to(system_identifier::text||':'||current_database(),'UTF8')),'hex') FROM pg_catalog.pg_control_system())
 OR length(btrim(coalesce(current_setting('lmr.release_review_reference',true),''))) NOT BETWEEN 12 AND 160
 THEN RAISE EXCEPTION 'Owner, target and independent review reference required' USING ERRCODE='42501'; END IF;
 IF p_authorization_reference IS NULL OR length(btrim(p_authorization_reference)) NOT BETWEEN 12 AND 500
 THEN RAISE EXCEPTION 'Approved appointment reference required' USING ERRCODE='22023'; END IF;
 LOCK TABLE registry_private.v2_launch_staff_appointments,
 registry_private.registration_administrators,public.fs_staff_grants,
 registry_private.identity_reviewer_grants,registry_private.v2_evidence_custodian_grants,
 registry_private.v2_legacy_supervisor_grants,registry_private.v2_batch_supervisor_grants IN SHARE ROW EXCLUSIVE MODE;
 PERFORM 1 FROM auth.users WHERE id IN(p_registry,p_cowl,p_curia) ORDER BY id FOR SHARE;
 checks:=registry_private.v2_launch_binding_preflight(p_registry,p_cowl,p_curia);
 IF EXISTS(SELECT 1 FROM jsonb_each(checks) x WHERE x.value IS DISTINCT FROM 'true'::jsonb)
 THEN RAISE EXCEPTION 'Approved accounts or grants do not match; stop and review' USING ERRCODE='42501'; END IF;
 SELECT * INTO existing FROM registry_private.v2_launch_staff_appointments WHERE singleton;
 IF FOUND THEN
  IF existing.authorization_reference IS DISTINCT FROM btrim(p_authorization_reference)
  THEN RAISE EXCEPTION 'Existing appointment reference differs; no overwrite' USING ERRCODE='42501'; END IF;
  RETURN jsonb_build_object('status','already_bound');
 END IF;
 INSERT INTO registry_private.v2_launch_staff_appointments(registry_actor,cowl_actor,curia_actor,authorization_reference)
 VALUES(p_registry,p_cowl,p_curia,btrim(p_authorization_reference));
 RETURN jsonb_build_object('status','bound');
END $$;
REVOKE ALL ON FUNCTION registry_private.v2_launch_binding_preflight(uuid,uuid,uuid),
 registry_private.v2_bind_launch_staff(uuid,uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER v2_launch_appointment_no_rewrite BEFORE UPDATE OR DELETE ON registry_private.v2_launch_staff_appointments
 FOR EACH ROW EXECUTE FUNCTION registry_private.v2_forbid_destructive();
CREATE TRIGGER v2_launch_appointment_no_truncate BEFORE TRUNCATE ON registry_private.v2_launch_staff_appointments
 FOR EACH STATEMENT EXECUTE FUNCTION registry_private.v2_forbid_destructive();

-- Ordered tranche 15: Documented investigation before a similar-name or transfer decision; parish history; approved backup administrator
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
 IF NOT registry_private.v2_release_ready() THEN RAISE EXCEPTION 'Restricted release not active' USING ERRCODE='42501'; END IF;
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

-- Explicitly reconcile new-object ACLs with managed default privileges.
-- The only new public service RPC is the trusted application manifest issuer
-- (plus the separate read-only release status probe defined below).
DO $new_acl$
DECLARE p record; t record; cols text; r text;
BEGIN
 FOR t IN SELECT c.oid,c.oid::regclass AS name,c.relrowsecurity FROM pg_class c
 WHERE c.relnamespace='registry_private'::regnamespace AND c.relkind='r'
 AND NOT EXISTS(SELECT 1 FROM pg_temp.rc1_preexisting_relations b WHERE b.oid=c.oid)
 LOOP
  IF NOT t.relrowsecurity THEN RAISE EXCEPTION 'New private table lacks RLS: %',t.name; END IF;
  EXECUTE format('REVOKE ALL ON TABLE %s FROM PUBLIC,anon,authenticated,service_role',t.name);
  SELECT string_agg(quote_ident(attname),',' ORDER BY attnum) INTO cols FROM pg_attribute
   WHERE attrelid=t.oid AND attnum>0 AND NOT attisdropped;
  EXECUTE format('REVOKE ALL PRIVILEGES (%s) ON TABLE %s FROM PUBLIC,anon,authenticated,service_role',cols,t.name);
  FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
   IF has_any_column_privilege(r,t.oid,'SELECT,INSERT,UPDATE,REFERENCES')
    OR has_table_privilege(r,t.oid,'DELETE,TRUNCATE,TRIGGER,MAINTAIN')
   THEN RAISE EXCEPTION 'Unexpected private relation grant: % %',t.name,r; END IF;
  END LOOP;
 END LOOP;
 FOR p IN SELECT n.nspname,f.oid,f.oid::regprocedure AS sig,f.proname FROM pg_proc f
 JOIN pg_namespace n ON n.oid=f.pronamespace
 WHERE n.nspname IN ('registry_private','public')
 AND NOT EXISTS(SELECT 1 FROM pg_temp.rc1_preexisting_routines b WHERE b.oid=f.oid)
 LOOP
  EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC,anon,authenticated,service_role',p.sig);
  IF p.nspname='public' THEN
   IF p.proname='registry_issue_application_csv_manifest_v2' THEN
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO service_role',p.sig);
   ELSIF p.proname LIKE 'registry%_v2' OR p.proname='staff_access_launch_roster_v1' THEN
    EXECUTE format('GRANT EXECUTE ON FUNCTION %s TO authenticated',p.sig);
   ELSE RAISE EXCEPTION 'Unexpected new public routine %',p.sig; END IF;
  END IF;
  FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
   IF has_function_privilege(r,p.oid,'EXECUTE') IS DISTINCT FROM
    (p.nspname='public' AND ((r='service_role' AND p.proname='registry_issue_application_csv_manifest_v2')
     OR (r='authenticated' AND p.proname<>'registry_issue_application_csv_manifest_v2')))
   THEN RAISE EXCEPTION 'Unexpected new routine execute: % %',p.sig,r; END IF;
  END LOOP;
 END LOOP;
 FOR t IN SELECT unnest(ARRAY['public.members','public.member_ministries','public.duplicate_flags','public.audit_logs','public.import_batches'])::regclass AS name LOOP
  EXECUTE format('REVOKE MAINTAIN ON TABLE %s FROM PUBLIC,anon,authenticated,service_role',t.name);
  FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
   IF has_table_privilege(r,t.name,'INSERT,UPDATE,DELETE,TRUNCATE,TRIGGER,REFERENCES,MAINTAIN')
    OR has_any_column_privilege(r,t.name,'INSERT,UPDATE,REFERENCES')
   THEN RAISE EXCEPTION 'Unexpected core mutation grant: % %',t.name,r; END IF;
  END LOOP;
 END LOOP;
 IF EXISTS(SELECT 1 FROM pg_proc f JOIN pg_namespace n ON n.oid=f.pronamespace
  WHERE n.nspname='registry_private' AND f.proname LIKE '%fixture%')
 THEN RAISE EXCEPTION 'Fixture-only routine forbidden in operational candidate'; END IF;
 IF EXISTS(SELECT 1 FROM registry_private.identity_reviewer_grants)
 OR EXISTS(SELECT 1 FROM registry_private.v2_evidence_custodian_grants)
 OR EXISTS(SELECT 1 FROM registry_private.v2_legacy_supervisor_grants)
 OR EXISTS(SELECT 1 FROM registry_private.v2_batch_supervisor_grants)
 OR EXISTS(SELECT 1 FROM registry_private.v2_launch_staff_appointments)
 THEN RAISE EXCEPTION 'Operational DDL cannot assign staff or independent grants'; END IF;
END $new_acl$;

-- Prepared databases deny all new v2 operations. Owner-only activation
-- and freeze are separate, explicitly authorized transactions. No API mutation RPC.
CREATE TABLE registry_private.v2_release_state(
 singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton),
 contract_version text NOT NULL CHECK(contract_version='rc1-restricted-v1'),
 target_fingerprint text NOT NULL CHECK(target_fingerprint ~ '^[0-9a-f]{64}$'),
 catalog_fingerprint text NOT NULL CHECK(catalog_fingerprint ~ '^[0-9a-f]{64}$'),
 phase text NOT NULL CHECK(phase IN ('prepared','active','frozen')),
 prepared_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 activated_at timestamptz,
 artifact_sha256 text CHECK(artifact_sha256 ~ '^[0-9a-f]{64}$'),
 application_sha text CHECK(application_sha ~ '^[0-9a-f]{40}$'),
 review_reference text,
 recovery_reference text,
 change_reference text,
 frozen_at timestamptz,
 freeze_reference text,
 CHECK((phase='prepared' AND activated_at IS NULL AND artifact_sha256 IS NULL AND application_sha IS NULL AND review_reference IS NULL AND recovery_reference IS NULL AND change_reference IS NULL)
    OR (phase IN ('active','frozen') AND activated_at IS NOT NULL AND artifact_sha256 IS NOT NULL AND application_sha IS NOT NULL AND review_reference IS NOT NULL AND recovery_reference IS NOT NULL AND change_reference IS NOT NULL)),
 CHECK((phase='frozen')=(frozen_at IS NOT NULL AND freeze_reference IS NOT NULL))
);
ALTER TABLE registry_private.v2_release_state ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON registry_private.v2_release_state FROM PUBLIC,anon,authenticated,service_role;
-- Permanent record of every version the owner approved, withdrew or froze.
CREATE TABLE registry_private.v2_release_history(
 id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 action text NOT NULL CHECK(action IN ('activated','version_approved','version_withdrawn','frozen')),
 application_sha text NOT NULL CHECK(application_sha ~ '^[0-9a-f]{40}$'),
 catalog_fingerprint text NOT NULL CHECK(catalog_fingerprint ~ '^[0-9a-f]{64}$'),
 artifact_sha256 text CHECK(artifact_sha256 ~ '^[0-9a-f]{64}$'),
 review_reference text,
 recovery_reference text,
 change_reference text NOT NULL,
 recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 CHECK(action NOT IN ('activated','version_approved') OR (artifact_sha256 IS NOT NULL AND review_reference IS NOT NULL AND recovery_reference IS NOT NULL))
);
ALTER TABLE registry_private.v2_release_history ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON registry_private.v2_release_history FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON SEQUENCE registry_private.v2_release_history_id_seq FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER v2_release_history_immutable BEFORE UPDATE OR DELETE ON registry_private.v2_release_history
 FOR EACH ROW EXECUTE FUNCTION registry_private.v2_forbid_destructive();
CREATE TRIGGER v2_release_history_no_truncate BEFORE TRUNCATE ON registry_private.v2_release_history
 FOR EACH STATEMENT EXECUTE FUNCTION registry_private.v2_forbid_destructive();
-- Major PostgreSQL version only: a routine minor upgrade must not stop registration.
CREATE FUNCTION registry_private.v2_release_catalog_fingerprint() RETURNS text
LANGUAGE sql STABLE SET search_path='' AS $catalog$
WITH rels AS (
 SELECT n.nspname AS ns,c.relname AS name,c.oid,c.relkind,c.relrowsecurity,c.relforcerowsecurity,c.relowner,c.relacl
 FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
 WHERE (n.nspname IN ('public','registry_private') AND c.relkind IN ('r','p','v','m','S')) OR (n.nspname='storage' AND c.relname IN ('objects','buckets'))
), catalog AS (
 SELECT 'relations' AS section, ns||'.'||name AS name,
 jsonb_build_array(relkind,relrowsecurity,relforcerowsecurity,pg_get_userbyid(relowner),relacl::text) AS value FROM rels
 UNION ALL
 SELECT 'columns',r.ns||'.'||r.name||'.'||a.attname,jsonb_build_array(a.attnum,format_type(a.atttypid,a.atttypmod),a.attnotnull,a.attidentity,a.attgenerated,pg_get_expr(d.adbin,d.adrelid),a.attacl::text)
 FROM rels r JOIN pg_attribute a ON a.attrelid=r.oid LEFT JOIN pg_attrdef d ON d.adrelid=a.attrelid AND d.adnum=a.attnum WHERE a.attnum>0 AND NOT a.attisdropped
 UNION ALL
 SELECT 'constraints',r.ns||'.'||r.name||'.'||c.conname,jsonb_build_array(pg_get_constraintdef(c.oid),c.convalidated)
 FROM rels r JOIN pg_constraint c ON c.conrelid=r.oid
 UNION ALL
 SELECT 'indexes',r.ns||'.'||r.name||'.'||i.relname,jsonb_build_array(pg_get_indexdef(i.oid),x.indisvalid,x.indisready)
 FROM rels r JOIN pg_index x ON x.indrelid=r.oid JOIN pg_class i ON i.oid=x.indexrelid
 UNION ALL
 SELECT 'routines',n.nspname||'.'||p.proname||'('||pg_get_function_identity_arguments(p.oid)||')',jsonb_build_array(pg_get_functiondef(p.oid),pg_get_userbyid(p.proowner),p.prosecdef,p.proacl::text)
 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname IN ('public','registry_private') AND p.prokind='f'
 UNION ALL
 SELECT 'policies',schemaname||'.'||tablename||'.'||policyname,jsonb_build_array(permissive,roles,cmd,qual,with_check)
 FROM pg_policies WHERE schemaname IN ('public','registry_private','storage')
 UNION ALL
 SELECT 'triggers',r.ns||'.'||r.name||'.'||t.tgname,jsonb_build_array(pg_get_triggerdef(t.oid),t.tgenabled)
 FROM rels r JOIN pg_trigger t ON t.tgrelid=r.oid WHERE NOT t.tgisinternal
 UNION ALL
 SELECT 'defaults',pg_get_userbyid(d.defaclrole)||':'||coalesce(n.nspname,'GLOBAL')||':'||d.defaclobjtype::text,jsonb_build_array(d.defaclacl::text)
 FROM pg_default_acl d LEFT JOIN pg_namespace n ON n.oid=d.defaclnamespace WHERE d.defaclnamespace=0 OR n.nspname IN ('public','registry_private','storage')
 UNION ALL
 SELECT 'role_rights',r.ns||'.'||r.name||':'||a.rolname,jsonb_build_array(has_table_privilege(a.oid,r.oid,'SELECT'),has_table_privilege(a.oid,r.oid,'INSERT'),has_table_privilege(a.oid,r.oid,'UPDATE'),has_table_privilege(a.oid,r.oid,'DELETE'),has_table_privilege(a.oid,r.oid,'TRUNCATE'),has_table_privilege(a.oid,r.oid,'TRIGGER'),has_table_privilege(a.oid,r.oid,'REFERENCES'),has_table_privilege(a.oid,r.oid,'MAINTAIN'),has_any_column_privilege(a.oid,r.oid,'INSERT'),has_any_column_privilege(a.oid,r.oid,'UPDATE'))
 FROM rels r CROSS JOIN pg_roles a WHERE r.relkind IN ('r','p','v','m') AND a.rolname IN ('anon','authenticated','service_role')
 UNION ALL
 SELECT 'routine_rights',n.nspname||'.'||p.proname||'('||pg_get_function_identity_arguments(p.oid)||'):'||r.rolname,
 jsonb_build_array(has_function_privilege(r.oid,p.oid,'EXECUTE'))
 FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace CROSS JOIN pg_roles r
 WHERE n.nspname IN ('public','registry_private') AND p.prokind='f' AND r.rolname IN ('anon','authenticated','service_role')
 UNION ALL
 SELECT 'schema_rights',n.nspname||':'||r.rolname,jsonb_build_array(has_schema_privilege(r.oid,n.oid,'USAGE'),has_schema_privilege(r.oid,n.oid,'CREATE'))
 FROM pg_namespace n CROSS JOIN pg_roles r WHERE n.nspname IN ('public','registry_private','storage','auth') AND r.rolname IN ('anon','authenticated','service_role')
 UNION ALL
 SELECT 'api_roles',a.rolname||':'||b.rolname,jsonb_build_array(a.rolsuper,a.rolbypassrls,a.rolcreaterole,a.rolcreatedb,pg_has_role(a.oid,b.oid,'MEMBER'))
 FROM pg_roles a CROSS JOIN pg_roles b WHERE a.rolname IN ('anon','authenticated','service_role') AND b.rolname IN ('anon','authenticated','service_role','postgres')
 UNION ALL
 SELECT 'document_bucket_visibility',b.id,jsonb_build_array(b.public)
 FROM storage.buckets b WHERE b.id='member-documents'
 UNION ALL
 SELECT 'native_distance_extension',e.extname,jsonb_build_array(e.extversion,n.nspname,pg_get_userbyid(e.extowner))
 FROM pg_extension e JOIN pg_namespace n ON n.oid=e.extnamespace WHERE e.extname='fuzzystrmatch'
 UNION ALL
 SELECT 'native_distance_function',p.oid::regprocedure::text,
 jsonb_build_array(pg_get_functiondef(p.oid),pg_get_userbyid(p.proowner),p.proacl::text,
 EXISTS(SELECT 1 FROM pg_depend d JOIN pg_extension e ON e.oid=d.refobjid
   WHERE d.classid='pg_proc'::regclass AND d.refclassid='pg_extension'::regclass AND d.deptype='e' AND d.objid=p.oid AND e.extname='fuzzystrmatch'))
 FROM pg_proc p WHERE p.oid=to_regprocedure('extensions.levenshtein_less_equal(text,text,integer)')
), digest AS (
 SELECT section,count(*)::int AS objects,encode(sha256(convert_to(jsonb_agg(jsonb_build_array(name,value) ORDER BY name COLLATE "C")::text,'UTF8')),'hex') AS sha256 FROM catalog GROUP BY section
)
SELECT encode(sha256(convert_to(jsonb_build_object('major_version',current_setting('server_version_num')::int/10000,'catalog_fingerprints',jsonb_agg(to_jsonb(digest) ORDER BY section))::text,'UTF8')),'hex') FROM digest
$catalog$;
REVOKE ALL ON FUNCTION registry_private.v2_release_catalog_fingerprint() FROM PUBLIC,anon,authenticated,service_role;
-- Launch only: every approved account and grant, finance included, must match.
CREATE FUNCTION registry_private.v2_launch_staff_matches() RETURNS boolean
LANGUAGE plpgsql STABLE SET search_path='' AS $launch$
DECLARE a registry_private.v2_launch_staff_appointments%ROWTYPE; checks jsonb;
BEGIN
 SELECT * INTO a FROM registry_private.v2_launch_staff_appointments WHERE singleton;
 IF NOT FOUND THEN RETURN false; END IF;
 checks:=registry_private.v2_launch_binding_preflight(a.registry_actor,a.cowl_actor,a.curia_actor);
 RETURN NOT EXISTS(SELECT 1 FROM jsonb_each(checks) x WHERE x.value IS DISTINCT FROM 'true'::jsonb);
END $launch$;
-- After launch, registration depends on Registry accounts only: the approved
-- administrator or the current backup must be able to sign in, and nobody else
-- may be an administrator. Finance access is reported, never a reason to stop.
CREATE FUNCTION registry_private.v2_release_staff_matches() RETURNS boolean
LANGUAGE plpgsql STABLE SET search_path='' AS $staff$
DECLARE a registry_private.v2_launch_staff_appointments%ROWTYPE; approved uuid[];
BEGIN
 SELECT * INTO a FROM registry_private.v2_launch_staff_appointments WHERE singleton;
 IF NOT FOUND THEN RETURN false; END IF;
 approved:=array_remove(ARRAY[a.registry_actor,registry_private.v2_current_backup()],NULL);
 RETURN EXISTS(SELECT 1 FROM registry_private.registration_administrators g JOIN auth.users u ON u.id=g.user_id
   WHERE g.active AND g.revoked_at IS NULL AND g.user_id=ANY(approved)
   AND nullif(btrim(u.email),'') IS NOT NULL AND u.email_confirmed_at IS NOT NULL
   AND NOT coalesce(u.is_anonymous,false) AND (u.banned_until IS NULL OR u.banned_until<=now()))
  AND NOT EXISTS(SELECT 1 FROM registry_private.registration_administrators g
   WHERE g.active AND g.revoked_at IS NULL AND NOT g.user_id=ANY(approved))
  AND (registry_private.v2_launch_binding_preflight(a.registry_actor,a.cowl_actor,a.curia_actor)->'independent_roles_unassigned')='true'::jsonb;
END $staff$;
CREATE FUNCTION registry_private.v2_release_ready() RETURNS boolean
LANGUAGE plpgsql STABLE SET search_path='' AS $ready$
DECLARE s registry_private.v2_release_state%ROWTYPE; target text;
BEGIN
 SELECT * INTO s FROM registry_private.v2_release_state WHERE singleton;
 IF NOT FOUND OR s.phase<>'active' THEN RETURN false; END IF;
 SELECT encode(sha256(convert_to(system_identifier::text||':'||current_database(),'UTF8')),'hex')
 INTO target FROM pg_catalog.pg_control_system();
 RETURN s.target_fingerprint=target AND s.catalog_fingerprint=registry_private.v2_release_catalog_fingerprint()
 AND EXISTS(SELECT 1 FROM storage.buckets WHERE id='member-documents' AND public IS FALSE)
 AND registry_private.v2_release_staff_matches();
END $ready$;
CREATE FUNCTION registry_private.v2_assert_release_active() RETURNS void
LANGUAGE plpgsql VOLATILE SET search_path='' AS $gate$
BEGIN
 PERFORM 1 FROM registry_private.v2_release_state WHERE singleton AND phase='active' FOR SHARE;
 IF NOT FOUND OR NOT registry_private.v2_release_ready() THEN
  RAISE EXCEPTION 'Restricted release inactive or incompatible' USING ERRCODE='42501';
 END IF;
END $gate$;
-- An owner must supply separately approved exact artifact/app, recovery,
-- review and institutional change-window references. These inputs are
-- anti-misdirection and traceability checks, not independent certification.
CREATE FUNCTION registry_private.v2_activate_release(
 p_catalog text,p_artifact text,p_application text,p_review text,p_recovery text,p_change text
) RETURNS text LANGUAGE plpgsql VOLATILE SET search_path='' SET lock_timeout='3s' AS $activate$
DECLARE s registry_private.v2_release_state%ROWTYPE; target text;
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'Owner-only activation' USING ERRCODE='42501'; END IF;
 SELECT * INTO s FROM registry_private.v2_release_state WHERE singleton FOR UPDATE;
 IF NOT FOUND OR s.phase<>'prepared' THEN RAISE EXCEPTION 'Release not prepared or already activated' USING ERRCODE='42501'; END IF;
 SELECT encode(sha256(convert_to(system_identifier::text||':'||current_database(),'UTF8')),'hex')
 INTO target FROM pg_catalog.pg_control_system();
 IF target IS DISTINCT FROM s.target_fingerprint OR current_setting('lmr.release_target_fingerprint',true) IS DISTINCT FROM target
 THEN RAISE EXCEPTION 'Activation target mismatch' USING ERRCODE='42501'; END IF;
 -- Check private-bucket state without a row lock: this owner-only activation
 -- must not require UPDATE privilege on Supabase-managed storage.buckets.
 -- Missing, NULL or public denies activation; readiness/status recheck drift.
 PERFORM 1 FROM storage.buckets WHERE id='member-documents' AND public IS FALSE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Private member-documents bucket required for activation' USING ERRCODE='42501'; END IF;
 IF p_catalog IS DISTINCT FROM s.catalog_fingerprint OR p_catalog IS DISTINCT FROM registry_private.v2_release_catalog_fingerprint()
 THEN RAISE EXCEPTION 'Activation catalog mismatch' USING ERRCODE='42501'; END IF;
 IF coalesce(p_artifact,'') !~ '^[0-9a-f]{64}$' OR coalesce(p_application,'') !~ '^[0-9a-f]{40}$'
 OR length(btrim(coalesce(p_review,''))) NOT BETWEEN 12 AND 160
 OR length(btrim(coalesce(p_recovery,''))) NOT BETWEEN 12 AND 160
 OR length(btrim(coalesce(p_change,''))) NOT BETWEEN 12 AND 160
 OR current_setting('lmr.release_review_reference',true) IS DISTINCT FROM p_review
 OR p_review=p_recovery OR p_review=p_change OR p_recovery=p_change
 THEN RAISE EXCEPTION 'Exact artifact, application, independent review, recovery and change references required' USING ERRCODE='42501'; END IF;
 LOCK TABLE registry_private.v2_launch_staff_appointments,registry_private.registration_administrators,
 public.fs_staff_grants,registry_private.identity_reviewer_grants,registry_private.v2_evidence_custodian_grants,
 registry_private.v2_legacy_supervisor_grants,registry_private.v2_batch_supervisor_grants IN SHARE ROW EXCLUSIVE MODE;
 PERFORM 1 FROM auth.users u JOIN registry_private.v2_launch_staff_appointments a
 ON u.id IN(a.registry_actor,a.cowl_actor,a.curia_actor) ORDER BY u.id FOR SHARE OF u;
 IF NOT registry_private.v2_launch_staff_matches() THEN RAISE EXCEPTION 'Approved staff binding mismatch' USING ERRCODE='42501'; END IF;
 UPDATE registry_private.v2_release_state SET phase='active',activated_at=clock_timestamp(),artifact_sha256=p_artifact,
 application_sha=p_application,review_reference=p_review,recovery_reference=p_recovery,change_reference=p_change WHERE singleton;
 INSERT INTO registry_private.v2_release_history(action,application_sha,catalog_fingerprint,artifact_sha256,review_reference,recovery_reference,change_reference)
 VALUES('activated',p_application,p_catalog,p_artifact,p_review,p_recovery,p_change);
 RETURN 'active';
END $activate$;
-- App versions approved for the database structure in force now. A version
-- approved for an older structure must be approved again before it counts.
CREATE FUNCTION registry_private.v2_approved_versions() RETURNS text[]
LANGUAGE sql STABLE SET search_path='' AS $approved$
 SELECT coalesce(array_agg(q.application_sha ORDER BY q.id DESC),'{}'::text[]) FROM (
  SELECT DISTINCT ON (h.application_sha) h.id,h.application_sha,h.action,h.catalog_fingerprint
  FROM registry_private.v2_release_history h WHERE h.action<>'frozen' ORDER BY h.application_sha,h.id DESC
 ) q JOIN registry_private.v2_release_state s ON s.singleton AND s.phase='active'
 WHERE q.action<>'version_withdrawn' AND q.catalog_fingerprint=s.catalog_fingerprint
$approved$;
-- Owner-only. Approves one exact app version against the exact live database
-- structure. Use before a deployment, or in the same transaction as a reviewed
-- migration. It cannot reopen a frozen release or move to another database.
CREATE FUNCTION registry_private.v2_approve_release_version(
 p_catalog text,p_artifact text,p_application text,p_review text,p_recovery text,p_change text
) RETURNS text LANGUAGE plpgsql VOLATILE SET search_path='' SET lock_timeout='3s' AS $approve$
DECLARE s registry_private.v2_release_state%ROWTYPE; target text;
BEGIN
 IF current_user<>'postgres' THEN RAISE EXCEPTION 'Owner-only approval' USING ERRCODE='42501'; END IF;
 SELECT * INTO s FROM registry_private.v2_release_state WHERE singleton FOR UPDATE;
 IF NOT FOUND OR s.phase<>'active' THEN RAISE EXCEPTION 'Active release required; a frozen release stays frozen' USING ERRCODE='42501'; END IF;
 SELECT encode(sha256(convert_to(system_identifier::text||':'||current_database(),'UTF8')),'hex')
 INTO target FROM pg_catalog.pg_control_system();
 IF target IS DISTINCT FROM s.target_fingerprint OR current_setting('lmr.release_target_fingerprint',true) IS DISTINCT FROM target
 THEN RAISE EXCEPTION 'Approval target mismatch' USING ERRCODE='42501'; END IF;
 PERFORM 1 FROM storage.buckets WHERE id='member-documents' AND public IS FALSE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Private member-documents bucket required for approval' USING ERRCODE='42501'; END IF;
 IF p_catalog IS DISTINCT FROM registry_private.v2_release_catalog_fingerprint()
 THEN RAISE EXCEPTION 'Approval catalog mismatch' USING ERRCODE='42501'; END IF;
 IF coalesce(p_artifact,'') !~ '^[0-9a-f]{64}$' OR coalesce(p_application,'') !~ '^[0-9a-f]{40}$'
 OR length(btrim(coalesce(p_review,''))) NOT BETWEEN 12 AND 160
 OR length(btrim(coalesce(p_recovery,''))) NOT BETWEEN 12 AND 160
 OR length(btrim(coalesce(p_change,''))) NOT BETWEEN 12 AND 160
 OR current_setting('lmr.release_review_reference',true) IS DISTINCT FROM p_review
 OR p_review=p_recovery OR p_review=p_change OR p_recovery=p_change
 THEN RAISE EXCEPTION 'Exact artifact, application, independent review, recovery and change references required' USING ERRCODE='42501'; END IF;
 IF p_catalog=s.catalog_fingerprint AND p_application=ANY(registry_private.v2_approved_versions())
 THEN RAISE EXCEPTION 'Version already approved' USING ERRCODE='42501'; END IF;
 UPDATE registry_private.v2_release_state SET catalog_fingerprint=p_catalog,artifact_sha256=p_artifact,application_sha=p_application,
  review_reference=p_review,recovery_reference=p_recovery,change_reference=p_change WHERE singleton;
 INSERT INTO registry_private.v2_release_history(action,application_sha,catalog_fingerprint,artifact_sha256,review_reference,recovery_reference,change_reference)
 VALUES('version_approved',p_application,p_catalog,p_artifact,p_review,p_recovery,p_change);
 RETURN CASE WHEN registry_private.v2_release_ready() THEN 'approved' ELSE 'approved_but_staff_accounts_need_attention' END;
END $approve$;
-- Owner-only. Stops one bad version, for example after rolling back from it.
CREATE FUNCTION registry_private.v2_withdraw_release_version(p_application text,p_reference text) RETURNS text
LANGUAGE plpgsql VOLATILE SET search_path='' SET lock_timeout='3s' AS $withdraw$
DECLARE s registry_private.v2_release_state%ROWTYPE; remaining text[]; h registry_private.v2_release_history%ROWTYPE;
BEGIN
 IF current_user<>'postgres' OR length(btrim(coalesce(p_reference,''))) NOT BETWEEN 12 AND 160
 OR current_setting('lmr.release_target_fingerprint',true) IS DISTINCT FROM
  (SELECT encode(sha256(convert_to(system_identifier::text||':'||current_database(),'UTF8')),'hex') FROM pg_catalog.pg_control_system())
 THEN RAISE EXCEPTION 'Owner, correct target and withdrawal reference required' USING ERRCODE='42501'; END IF;
 SELECT * INTO s FROM registry_private.v2_release_state WHERE singleton FOR UPDATE;
 IF NOT FOUND OR s.phase<>'active' THEN RAISE EXCEPTION 'Active release required' USING ERRCODE='42501'; END IF;
 remaining:=registry_private.v2_approved_versions();
 IF p_application IS NULL OR NOT p_application=ANY(remaining) THEN RAISE EXCEPTION 'Version is not approved now' USING ERRCODE='42501'; END IF;
 remaining:=array_remove(remaining,p_application);
 IF cardinality(remaining)=0 THEN RAISE EXCEPTION 'Approve a replacement first, or use the emergency freeze' USING ERRCODE='42501'; END IF;
 INSERT INTO registry_private.v2_release_history(action,application_sha,catalog_fingerprint,change_reference)
 VALUES('version_withdrawn',p_application,s.catalog_fingerprint,p_reference);
 IF s.application_sha=p_application THEN
  SELECT * INTO h FROM registry_private.v2_release_history WHERE application_sha=remaining[1] AND action IN ('activated','version_approved') ORDER BY id DESC LIMIT 1;
  UPDATE registry_private.v2_release_state SET application_sha=h.application_sha,artifact_sha256=h.artifact_sha256,
   review_reference=h.review_reference,recovery_reference=h.recovery_reference,change_reference=h.change_reference WHERE singleton;
 END IF;
 RETURN 'withdrawn';
END $withdraw$;
CREATE FUNCTION registry_private.v2_freeze_release(p_reference text) RETURNS text
LANGUAGE plpgsql VOLATILE SET search_path='' SET lock_timeout='3s' AS $freeze$
BEGIN
 IF current_user<>'postgres' OR length(btrim(coalesce(p_reference,''))) NOT BETWEEN 12 AND 160
 OR current_setting('lmr.release_target_fingerprint',true) IS DISTINCT FROM
  (SELECT encode(sha256(convert_to(system_identifier::text||':'||current_database(),'UTF8')),'hex') FROM pg_catalog.pg_control_system())
 THEN RAISE EXCEPTION 'Owner, correct target and freeze reference required' USING ERRCODE='42501'; END IF;
 UPDATE registry_private.v2_release_state SET phase='frozen',frozen_at=clock_timestamp(),freeze_reference=p_reference
 WHERE singleton AND phase='active';
 IF NOT FOUND THEN RAISE EXCEPTION 'Active release required' USING ERRCODE='42501'; END IF;
 INSERT INTO registry_private.v2_release_history(action,application_sha,catalog_fingerprint,change_reference)
 SELECT 'frozen',application_sha,catalog_fingerprint,p_reference FROM registry_private.v2_release_state WHERE singleton;
 RETURN 'frozen';
END $freeze$;
REVOKE ALL ON FUNCTION registry_private.v2_launch_staff_matches(),registry_private.v2_release_staff_matches(),registry_private.v2_release_ready(),
 registry_private.v2_assert_release_active(),registry_private.v2_activate_release(text,text,text,text,text,text),
 registry_private.v2_approved_versions(),registry_private.v2_approve_release_version(text,text,text,text,text,text),
 registry_private.v2_withdraw_release_version(text,text),registry_private.v2_freeze_release(text) FROM PUBLIC,anon,authenticated,service_role;
CREATE FUNCTION public.registry_release_status_v1() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $status$
DECLARE s registry_private.v2_release_state%ROWTYPE; target text; observed text; compatible boolean;
BEGIN
 SELECT * INTO s FROM registry_private.v2_release_state WHERE singleton;
 IF NOT FOUND THEN RETURN jsonb_build_object('compatible',false,'activated',false); END IF;
 SELECT encode(sha256(convert_to(system_identifier::text||':'||current_database(),'UTF8')),'hex')
 INTO target FROM pg_catalog.pg_control_system();
 observed:=registry_private.v2_release_catalog_fingerprint();
 compatible:=target=s.target_fingerprint AND observed=s.catalog_fingerprint
  AND EXISTS(SELECT 1 FROM storage.buckets WHERE id='member-documents' AND public IS FALSE);
 RETURN jsonb_build_object('contract_version',s.contract_version,
  'target_fingerprint',target,'catalog_fingerprint',observed,'phase',s.phase,
  'artifact_sha256',s.artifact_sha256,'application_sha',s.application_sha,
  'approved_application_shas',to_jsonb(registry_private.v2_approved_versions()),
  'compatible',compatible,'activated',s.phase='active' AND compatible AND registry_private.v2_release_staff_matches(),
  'all_staff_accounts_match',registry_private.v2_launch_staff_matches());
END $status$;
REVOKE ALL ON FUNCTION public.registry_release_status_v1() FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.registry_release_status_v1() TO service_role;
DO $status_acl$
DECLARE r text; f text;
BEGIN
 FOREACH r IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
  IF has_any_column_privilege(r,'registry_private.v2_release_state','SELECT,INSERT,UPDATE,REFERENCES')
   OR has_table_privilege(r,'registry_private.v2_release_state','DELETE,TRUNCATE,TRIGGER,MAINTAIN')
   OR has_any_column_privilege(r,'registry_private.v2_release_history','SELECT,INSERT,UPDATE,REFERENCES')
   OR has_table_privilege(r,'registry_private.v2_release_history','DELETE,TRUNCATE,TRIGGER,MAINTAIN')
  THEN RAISE EXCEPTION 'Unexpected private release-state access'; END IF;
  FOREACH f IN ARRAY ARRAY['registry_private.v2_release_catalog_fingerprint()','registry_private.v2_launch_staff_matches()','registry_private.v2_release_staff_matches()',
   'registry_private.v2_release_ready()','registry_private.v2_assert_release_active()',
   'registry_private.v2_activate_release(text,text,text,text,text,text)','registry_private.v2_freeze_release(text)',
   'registry_private.v2_approved_versions()','registry_private.v2_approve_release_version(text,text,text,text,text,text)',
   'registry_private.v2_withdraw_release_version(text,text)'] LOOP
   IF has_function_privilege(r,f,'EXECUTE') THEN RAISE EXCEPTION 'Unexpected release control execute: % %',r,f; END IF;
  END LOOP;
 END LOOP;
 IF has_function_privilege('anon','public.registry_release_status_v1()','EXECUTE')
 OR has_function_privilege('authenticated','public.registry_release_status_v1()','EXECUTE')
 OR NOT has_function_privilege('service_role','public.registry_release_status_v1()','EXECUTE')
 OR has_any_column_privilege('service_role','registry_private.v2_release_state','SELECT,INSERT,UPDATE,REFERENCES')
 OR has_table_privilege('service_role','registry_private.v2_release_state','DELETE,TRUNCATE,TRIGGER,MAINTAIN')
 THEN RAISE EXCEPTION 'Unexpected release state ACL'; END IF;
END $status_acl$;
INSERT INTO registry_private.v2_release_state(contract_version,target_fingerprint,catalog_fingerprint,phase)
 VALUES('rc1-restricted-v1',current_setting('lmr.release_target_fingerprint'),
 registry_private.v2_release_catalog_fingerprint(),'prepared');
NOTIFY pgrst,'reload schema';
COMMIT;
