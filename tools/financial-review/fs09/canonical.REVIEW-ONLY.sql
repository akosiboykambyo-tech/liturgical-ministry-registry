\set ON_ERROR_STOP on
-- Additive FS-09D unified-revision gateway; synthetic fixture only, not a migration.
DO $$ BEGIN IF current_database()<>'lmr_fs08_disposable' OR inet_server_addr() IS NOT NULL OR current_setting('port')<>'55438' THEN RAISE EXCEPTION 'disposable only'; END IF; END $$;
BEGIN;
SET LOCAL ROLE fs09_owner;
SET LOCAL search_path=pg_catalog,fs09_private,pg_temp;
CREATE TABLE fs09_private.unified_revision(
 i uuid PRIMARY KEY REFERENCES institution(id), revision bigint NOT NULL DEFAULT 0 CHECK(revision>=0)
);
CREATE TABLE fs09_private.unified_event(
 i uuid NOT NULL, s uuid NOT NULL, revision bigint NOT NULL CHECK(revision>0),
 actor uuid NOT NULL REFERENCES principal(id), session_id uuid NOT NULL, request_id uuid NOT NULL,
 channel text NOT NULL CHECK(channel IN ('verify_operation','apply_operation','document','security')),
 digest bytea NOT NULL CHECK(octet_length(digest)=32), result jsonb NOT NULL,
 committed_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 PRIMARY KEY(i,revision), UNIQUE(i,actor,request_id),
 FOREIGN KEY(i,s) REFERENCES scope(i,s), FOREIGN KEY(i,session_id,actor) REFERENCES session(i,id,actor)
);
INSERT INTO unified_revision(i) SELECT DISTINCT i FROM ledger_scope_map;
ALTER TABLE unified_revision ENABLE ROW LEVEL SECURITY;
ALTER TABLE unified_revision FORCE ROW LEVEL SECURITY;
CREATE POLICY owner_only ON unified_revision TO fs09_owner USING(true) WITH CHECK(true);
ALTER TABLE unified_event ENABLE ROW LEVEL SECURITY;
ALTER TABLE unified_event FORCE ROW LEVEL SECURITY;
CREATE POLICY owner_only ON unified_event TO fs09_owner USING(true) WITH CHECK(true);
CREATE TRIGGER immutable_history BEFORE UPDATE OR DELETE ON unified_event FOR EACH ROW EXECUTE FUNCTION deny_mutation();
CREATE TABLE fs09_private.unified_revocation(
 i uuid NOT NULL, revision bigint NOT NULL, s uuid NOT NULL, actor uuid NOT NULL,
 target uuid NOT NULL REFERENCES principal(id), kind text NOT NULL CHECK(kind IN ('operation','document')),
 selector jsonb NOT NULL, reason text NOT NULL CHECK(length(btrim(reason)) BETWEEN 1 AND 1000),
 PRIMARY KEY(i,revision), FOREIGN KEY(i,revision) REFERENCES unified_event(i,revision) DEFERRABLE INITIALLY DEFERRED,
 FOREIGN KEY(i,s) REFERENCES scope(i,s), CHECK(actor<>target)
);
ALTER TABLE unified_revocation ENABLE ROW LEVEL SECURITY;
ALTER TABLE unified_revocation FORCE ROW LEVEL SECURITY;
CREATE POLICY owner_only ON unified_revocation TO fs09_owner USING(true) WITH CHECK(true);
CREATE TRIGGER immutable_history BEFORE UPDATE OR DELETE ON unified_revocation FOR EACH ROW EXECUTE FUNCTION deny_mutation();

-- Lock order is authoritative FS08 institution -> FS09 institution -> unified revision.
-- No scope can resolve to a different underlying institution within this external boundary.
CREATE FUNCTION fs09_private.unified_lock(p_i uuid,p_s uuid) RETURNS bigint
LANGUAGE plpgsql SET search_path=pg_catalog,fs09_private,pg_temp AS $$
DECLARE m ledger_scope_map%ROWTYPE; r bigint;
BEGIN
 SELECT * INTO STRICT m FROM ledger_scope_map WHERE (i,s)=(p_i,p_s);
 PERFORM must(NOT EXISTS(SELECT 1 FROM ledger_scope_map q WHERE (q.i=p_i AND q.legacy_i<>m.legacy_i) OR (q.i<>p_i AND q.legacy_i=m.legacy_i)),'noncanonical institution mapping');
 PERFORM finance_v2_review.fs09d_lock(m.legacy_i);
 PERFORM 1 FROM institution WHERE id=p_i FOR UPDATE;
 SELECT revision INTO STRICT r FROM unified_revision WHERE i=p_i FOR UPDATE;
 PERFORM must(r=(SELECT count(*) FROM unified_event WHERE i=p_i) AND r=(SELECT coalesce(max(revision),0) FROM unified_event WHERE i=p_i),'unified revision history mismatch');
 RETURN r;
END$$;

CREATE FUNCTION fs09_api.command_v2(p_token text,p_mac text,p_i uuid,p_s uuid,p_request uuid,p_expected bigint,p_channel text,p_body jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fs09_private,pg_temp AS $$
DECLARE c jsonb; a uuid; needed capability; keys text[]; r bigint; cr bigint; lr bigint;
 m ledger_scope_map%ROWTYPE; prior unified_event%ROWTYPE; d bytea; answer jsonb; v jsonb;
 act text; target_actor uuid; target_legacy name; q operation_proof%ROWTYPE; replay boolean; admin_body jsonb; v_doc uuid; v_selector jsonb; revoke_kind text;
BEGIN
 PERFORM must(p_i IS NOT NULL AND p_s IS NOT NULL AND p_request IS NOT NULL AND p_expected>=0 AND jsonb_typeof(p_body)='object' AND length(p_body::text)<=2200000,'invalid unified envelope');
 c:=auth_assertion(p_token,p_mac,p_i);
 act:=p_body->>'action';
 CASE p_channel
 WHEN 'verify_operation' THEN keys:=ARRAY['action','id','actor','payload','ref','content_hex']; needed:='verify';
 WHEN 'apply_operation' THEN keys:=ARRAY['action','payload','proof']; needed:='stage';
 WHEN 'document' THEN keys:=ARRAY['action','payload','packet']; needed:=validate_shape(act,p_body->'payload'); PERFORM must(act IN ('stage','verify','record','decide','cancel'),'unsupported documentary command');
 WHEN 'security' THEN
   keys:=ARRAY['action','payload'];
   IF act IN ('revoke_operation_grant','revoke_document_grant') THEN
     needed:='revoke'; admin_body:=p_body->'payload';
     PERFORM must(jsonb_typeof(admin_body)='object' AND admin_body ?& ARRAY['actor','selector','reason'] AND (SELECT count(*) FROM jsonb_object_keys(admin_body))=3 AND jsonb_typeof(admin_body->'actor')='string' AND jsonb_typeof(admin_body->'reason')='string' AND length(btrim(admin_body->>'reason')) BETWEEN 1 AND 1000,'invalid scoped revocation');
     v_selector:=admin_body->'selector';
     IF act='revoke_operation_grant' THEN
       revoke_kind:='operation';
       PERFORM must(jsonb_typeof(v_selector)='object' AND v_selector ? 'action' AND (SELECT count(*) FROM jsonb_object_keys(v_selector))=1 AND jsonb_typeof(v_selector->'action')='string','invalid operation selector');
     ELSE
       revoke_kind:='document';
       PERFORM must(jsonb_typeof(v_selector)='object' AND v_selector ?& ARRAY['kind','action'] AND (SELECT count(*) FROM jsonb_object_keys(v_selector))=2 AND jsonb_typeof(v_selector->'kind')='string' AND jsonb_typeof(v_selector->'action')='string','invalid document selector');
     END IF;
   ELSE
     PERFORM must(act IN ('correct','review_correction','hold','revoke_session','revoke_grant'),'unsupported security command');
     needed:=validate_shape(act,p_body->'payload');
   END IF;
 ELSE RAISE EXCEPTION 'unsupported unified channel'; END CASE;
 PERFORM must(p_body ?& keys AND (SELECT count(*) FROM jsonb_object_keys(p_body))=cardinality(keys) AND jsonb_typeof(p_body->'action')='string' AND jsonb_typeof(p_body->'payload')='object','invalid unified shape');
 IF p_channel='document' THEN PERFORM must(jsonb_typeof(p_body->'packet') IN ('string','null'),'invalid document packet'); END IF;
 IF p_channel='verify_operation' THEN PERFORM must(jsonb_typeof(p_body->'id')='string' AND jsonb_typeof(p_body->'actor')='string' AND jsonb_typeof(p_body->'ref')='string' AND jsonb_typeof(p_body->'content_hex')='string','invalid proof envelope'); END IF;
 IF p_channel='apply_operation' THEN PERFORM must(jsonb_typeof(p_body->'proof')='string','invalid proof envelope'); END IF;
 PERFORM must(EXISTS(SELECT 1 FROM grant_row g WHERE (g.i,g.s,g.actor,g.cap)=(p_i,p_s,(c->>'sub')::uuid,needed) AND NOT g.revoked AND g.expires>clock_timestamp()),'scope or capability denied');
 r:=unified_lock(p_i,p_s);
 a:=fresh_actor(c,p_i,p_s,needed);
 SELECT * INTO STRICT m FROM ledger_scope_map WHERE (i,s)=(p_i,p_s);
 lr:=finance_v2_review.fs09d_lock(m.legacy_i);
 SELECT revision INTO STRICT cr FROM institution WHERE id=p_i;
 d:=sha256(convert_to(jsonb_build_object('channel',p_channel,'body',p_body)::text,'UTF8'));
 SELECT * INTO prior FROM unified_event WHERE (i,actor,request_id)=(p_i,a,p_request);
 replay:=FOUND;
 IF replay THEN
   PERFORM must((prior.s,prior.channel,prior.digest)=(p_s,p_channel,d),'unified replay conflict');
 ELSE
   PERFORM must(r=p_expected,'stale unified revision');
   -- Do not silently adopt requests created before this gateway was installed.
   PERFORM must(NOT EXISTS(SELECT 1 FROM command_log WHERE (i,actor,request_id)=(p_i,a,p_request)) AND NOT EXISTS(SELECT 1 FROM operation_apply WHERE (i,actor,request)=(p_i,a,p_request)) AND NOT EXISTS(SELECT 1 FROM document_event WHERE (i,actor,request)=(p_i,a,p_request)) AND NOT EXISTS(SELECT 1 FROM ledger_apply_log WHERE (i,actor,request)=(p_i,a,p_request)),'request predates unified boundary');
 END IF;
 CASE p_channel
 WHEN 'verify_operation' THEN
   target_actor:=(p_body->>'actor')::uuid;
   IF replay THEN
     PERFORM must((c->>'sid')::uuid=prior.session_id,'proof session changed');
     SELECT legacy_actor INTO STRICT target_legacy FROM ledger_actor_map WHERE i=p_i AND actor=target_actor;
     PERFORM finance_v2_review.fs09c_lock(m.legacy_i,m.legacy_s,target_legacy,act);
     PERFORM must(a<>target_actor AND operation_permitted(p_i,p_s,target_actor,act),'independent verifier and action grant required');
     SELECT * INTO STRICT q FROM operation_proof WHERE (i,s,id)=(p_i,p_s,(p_body->>'id')::uuid);
     PERFORM must((q.actor,q.verifier,q.action,q.payload,q.ref,q.bytes)=(target_actor,a,act,p_body->'payload',p_body->>'ref',decode(p_body->>'content_hex','hex')),'proof replay mismatch');
   ELSE
     PERFORM fs09_api.verify_operation(p_token,p_mac,p_i,p_s,(p_body->>'id')::uuid,target_actor,act,p_body->'payload',p_body->>'ref',p_body->>'content_hex');
   END IF;
   v:=jsonb_build_object('proof',p_body->>'id');
 WHEN 'apply_operation' THEN
   IF replay THEN PERFORM must(EXISTS(SELECT 1 FROM operation_apply WHERE (i,actor,request)=(p_i,a,p_request)),'missing operation replay evidence'); END IF;
   v:=fs09_api.apply_operation(p_token,p_mac,p_i,p_s,p_request,lr,act,p_body->'payload',(p_body->>'proof')::uuid);
 WHEN 'document' THEN
   IF replay THEN PERFORM must(EXISTS(SELECT 1 FROM document_event WHERE (i,actor,request)=(p_i,a,p_request)),'missing document replay evidence'); END IF;
   v:=fs09_api.document_command(p_token,p_mac,p_i,p_s,p_request,lr,cr,act,p_body->'payload',p_body->>'packet');
 WHEN 'security' THEN
   -- The accounting seal is intentionally not exposed until both stores can seal atomically.
   -- Docket decisions are nonmonetary; no institutional reversal/refund policy is invented.
   IF revoke_kind IS NOT NULL THEN
     target_actor:=(admin_body->>'actor')::uuid;
     PERFORM must(target_actor<>a,'self revocation denied');
     IF replay THEN
       PERFORM must(EXISTS(SELECT 1 FROM unified_revocation ur WHERE (ur.i,ur.revision,ur.s,ur.actor,ur.target,ur.kind,ur.selector,ur.reason)=(p_i,prior.revision,p_s,a,target_actor,revoke_kind,v_selector,admin_body->>'reason')),'missing scoped revocation evidence');
     ELSE
       IF revoke_kind='operation' THEN
         UPDATE operation_grant g SET revoked=true WHERE (g.i,g.s,g.actor,g.action)=(p_i,p_s,target_actor,v_selector->>'action') AND NOT g.revoked;
       ELSE
         UPDATE document_grant g SET revoked=true WHERE (g.i,g.s,g.actor,g.kind,g.action)=(p_i,p_s,target_actor,(v_selector->>'kind')::doc_kind,v_selector->>'action') AND NOT g.revoked;
       END IF;
       PERFORM must(FOUND,'scoped revocation denied');
       INSERT INTO unified_revocation(i,revision,s,actor,target,kind,selector,reason) VALUES(p_i,r+1,p_s,a,target_actor,revoke_kind,v_selector,admin_body->>'reason');
     END IF;
     v:=jsonb_build_object('action',act,'financial_write',false);
   ELSE
     IF act IN ('correct','review_correction') THEN
       IF act='correct' THEN v_doc:=(p_body->'payload'->>'document')::uuid;
       ELSE SELECT document INTO v_doc FROM (SELECT cc.doc AS document FROM correction cc WHERE (cc.i,cc.s,cc.id)=(p_i,p_s,(p_body->'payload'->>'id')::uuid)) z; END IF;
       PERFORM assert_document_log(p_i,p_s);
       PERFORM must(EXISTS(SELECT 1 FROM disposition ds WHERE (ds.i,ds.s,ds.doc)=(p_i,p_s,v_doc) AND ds.status='accepted') AND finance_v2_review.fs09d_disposition(m.legacy_i,m.legacy_s,v_doc::text)='accepted','correction requires paired accepted document');
     END IF;
     IF replay THEN PERFORM must(EXISTS(SELECT 1 FROM command_log WHERE (i,actor,request_id)=(p_i,a,p_request)),'missing security replay evidence'); END IF;
     v:=fs09_api.execute(p_token,p_mac,p_i,p_s,p_request,cr,act,p_body->'payload');
   END IF;
 END CASE;
 IF replay THEN PERFORM must((v-'ledger_revision'-'review_revision'-'revision')||jsonb_build_object('revision',prior.revision,'review_only',true)=prior.result,'unified replay result mismatch'); RETURN prior.result; END IF;
 r:=r+1;
 answer:=(v-'ledger_revision'-'review_revision'-'revision')||jsonb_build_object('revision',r,'review_only',true);
 INSERT INTO unified_event(i,s,revision,actor,session_id,request_id,channel,digest,result) VALUES(p_i,p_s,r,a,(c->>'sid')::uuid,p_request,p_channel,d,answer);
 UPDATE unified_revision SET revision=r WHERE i=p_i;
 RETURN answer;
END$$;

CREATE FUNCTION fs09_api.report_v2(p_token text,p_mac text,p_i uuid,p_s uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fs09_private,pg_temp AS $$
DECLARE c jsonb; r bigint; v jsonb;
BEGIN
 c:=auth_assertion(p_token,p_mac,p_i);
 PERFORM must(EXISTS(SELECT 1 FROM grant_row g WHERE (g.i,g.s,g.actor,g.cap)=(p_i,p_s,(c->>'sub')::uuid,'report'::capability) AND NOT g.revoked AND g.expires>clock_timestamp()),'scope or capability denied');
 r:=unified_lock(p_i,p_s);
 PERFORM fresh_actor(c,p_i,p_s,'report');
 v:=fs09_api.operational_report(p_token,p_mac,p_i,p_s);
 RETURN (v-'ledger_revision'-'review_revision'-'revision')||jsonb_build_object('revision',r,'review_only',true);
END$$;
REVOKE ALL ON TABLE unified_revision,unified_event,unified_revocation FROM PUBLIC,fs09_gateway;
REVOKE ALL ON FUNCTION unified_lock(uuid,uuid) FROM PUBLIC,fs09_gateway;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA fs09_api FROM PUBLIC,fs09_gateway;
GRANT EXECUTE ON FUNCTION fs09_api.command_v2(text,text,uuid,uuid,uuid,bigint,text,jsonb),fs09_api.report_v2(text,text,uuid,uuid) TO fs09_gateway;
COMMIT;
