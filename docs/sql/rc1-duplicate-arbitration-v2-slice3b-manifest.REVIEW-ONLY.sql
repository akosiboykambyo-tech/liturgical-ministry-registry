-- REVIEW ONLY. Disposable synthetic fixtures, never existing TEST or PROD.
BEGIN;
DO $$ BEGIN
 IF current_database()<>'lmr_v2_disposable' OR to_regclass('registry_private.v2_disposable_fixture') IS NULL
 THEN RAISE EXCEPTION 'Disposable fixture required'; END IF;
 IF NOT EXISTS(SELECT 1 FROM registry_private.v2_disposable_fixture WHERE marker='synthetic-rc1-v2')
 OR to_regclass('registry_private.v2_legacy_supervisor_grants') IS NULL
 THEN RAISE EXCEPTION 'Hardened fixture required'; END IF;
END $$;
CREATE TABLE registry_private.v2_csv_manifests (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 batch_id uuid NOT NULL UNIQUE REFERENCES public.import_batches(id) ON DELETE RESTRICT,
 file_sha256 text NOT NULL UNIQUE CHECK(file_sha256 ~ '^[0-9a-f]{64}$'),
 file_name text NOT NULL CHECK(length(file_name) BETWEEN 1 AND 240),
 byte_count integer NOT NULL CHECK(byte_count BETWEEN 1 AND 2097152),
 row_count integer NOT NULL CHECK(row_count BETWEEN 1 AND 3000),
 parser_version text NOT NULL CHECK(parser_version='lmr-fixture-csv-v1'),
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
-- Private issuer; fixture parser parses exact bytes before calling. The DB
-- hashes the bytes, not an untrusted supplied digest. It cannot verify CSV
-- parsing semantics itself: the parser is inside the trusted fixture boundary.
CREATE FUNCTION registry_private.v2_issue_fixture_csv_manifest(p_owner uuid,p_file_name text,p_bytes bytea,p_rows jsonb) RETURNS uuid
LANGUAGE plpgsql VOLATILE SET search_path='' SET lock_timeout='3s' AS $$
DECLARE h text; n integer; b uuid; m uuid; existing registry_private.v2_csv_manifests%ROWTYPE; fname text:=btrim(p_file_name);
BEGIN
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
  IF existing.file_name<>fname OR existing.row_count<>n OR EXISTS(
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
 VALUES(b,h,fname,octet_length(p_bytes),n,'lmr-fixture-csv-v1',p_owner) RETURNING id INTO m;
 INSERT INTO registry_private.v2_csv_manifest_rows(manifest_id,row_number,payload,payload_digest)
 SELECT m,i::integer,x,registry_private.v2_digest(x) FROM jsonb_array_elements(p_rows) WITH ORDINALITY e(x,i);
 RETURN m;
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
REVOKE ALL ON FUNCTION registry_private.v2_issue_fixture_csv_manifest(uuid,text,bytea,jsonb),
 registry_private.v2_lock() FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.registry_submit_batch_v2(uuid,text,text,integer,jsonb),
 public.registry_submit_manifest_chunk_v2(uuid,uuid,integer[]),public.registry_get_manifest_v2(uuid),
 public.registry_request_batch_recovery_v2(uuid,uuid,uuid,text),public.registry_approve_batch_recovery_v2(uuid,uuid,text)
 FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.registry_submit_batch_v2(uuid,text,text,integer,jsonb),
 public.registry_submit_manifest_chunk_v2(uuid,uuid,integer[]),public.registry_get_manifest_v2(uuid),
 public.registry_request_batch_recovery_v2(uuid,uuid,uuid,text),public.registry_approve_batch_recovery_v2(uuid,uuid,text) TO authenticated;
COMMIT;
