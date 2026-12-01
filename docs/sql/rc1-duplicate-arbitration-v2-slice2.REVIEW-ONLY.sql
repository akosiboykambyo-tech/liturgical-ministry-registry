-- REVIEW ONLY: extension of Slice 1, dedicated synthetic database ONLY.
-- Never install on existing TEST/PROD. No executable migration.
BEGIN;
DO $$ BEGIN
 IF current_database()<>'lmr_v2_disposable' OR to_regclass('registry_private.v2_disposable_fixture') IS NULL
 THEN RAISE EXCEPTION 'Disposable fixture required'; END IF;
 IF NOT EXISTS(SELECT 1 FROM registry_private.v2_disposable_fixture WHERE marker='synthetic-rc1-v2')
 OR to_regprocedure('public.registry_submit_registration_v2(uuid,jsonb)') IS NULL
 THEN RAISE EXCEPTION 'Slice 1 fixture required'; END IF;
END $$;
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
COMMIT;
