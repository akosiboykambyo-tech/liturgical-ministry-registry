-- REVIEW ONLY: Slice 3A legacy supervision / conflict recovery.
-- No production or existing TEST use. No terminal legacy identity decisions.
BEGIN;
DO $$ BEGIN
 IF current_database()<>'lmr_v2_disposable' OR to_regclass('registry_private.v2_disposable_fixture') IS NULL
 THEN RAISE EXCEPTION 'Disposable fixture required'; END IF;
 IF NOT EXISTS(SELECT 1 FROM registry_private.v2_disposable_fixture WHERE marker='synthetic-rc1-v2')
 OR to_regclass('registry_private.v2_review_evidence') IS NULL
 THEN RAISE EXCEPTION 'Slice 3A required'; END IF;
END $$;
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
COMMIT;
