\set ON_ERROR_STOP on
-- FS09C. Review-only disposable database, not a migration.
DO $$ BEGIN IF current_database()<>'lmr_fs08_disposable' OR inet_server_addr() IS NOT NULL OR current_setting('port')<>'55438' THEN RAISE EXCEPTION 'disposable only'; END IF; END $$;
BEGIN;
SET LOCAL ROLE fs08_owner;
SET LOCAL search_path=pg_catalog,finance_v2_review,pg_temp;
CREATE FUNCTION finance_v2_review.fs09c_cap(p_action text) RETURNS text LANGUAGE sql IMMUTABLE SET search_path=pg_catalog AS $$
 SELECT CASE p_action
 WHEN 'obligation' THEN 'obligation' WHEN 'claim' THEN 'claim' WHEN 'collection' THEN 'verify'
 WHEN 'booklet' THEN 'custody' WHEN 'ack_stock' THEN 'issue' WHEN 'flag' THEN 'custody'
 WHEN 'count' THEN 'issue' WHEN 'review_count' THEN 'custody' WHEN 'resolve_count' THEN 'custody'
 WHEN 'calibration' THEN 'issue' WHEN 'approve_calibration' THEN 'custody' WHEN 'retire_calibration' THEN 'custody'
 WHEN 'reserve' THEN 'issue' WHEN 'receipt' THEN 'issue' WHEN 'print_intent' THEN 'issue' WHEN 'print' THEN 'issue' WHEN 'recover_print' THEN 'custody'
 WHEN 'batch' THEN 'remit' WHEN 'submit' THEN 'remit' WHEN 'handover' THEN 'remit' WHEN 'discrepancy' THEN 'review' WHEN 'respond' THEN 'remit'
 WHEN 'budget' THEN 'prepare' WHEN 'approve_budget' THEN 'approve' WHEN 'request' THEN 'prepare' WHEN 'endorse' THEN 'approve'
 WHEN 'expense' THEN 'expense' WHEN 'return' THEN 'expense' WHEN 'report' THEN 'report' END
$$;
CREATE FUNCTION finance_v2_review.fs09c_lock(p_i text,p_s text,p_actor name,p_action text) RETURNS bigint
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,finance_v2_review,pg_temp AS $$
DECLARE r bigint; cap text:=fs09c_cap(p_action);
BEGIN
 PERFORM require_ok(cap IS NOT NULL,'unsupported operational action');
 SELECT revision INTO STRICT r FROM institution WHERE id=p_i FOR UPDATE;
 PERFORM require_ok(permitted(p_i,p_s,p_actor,cap) AND (p_action='report' OR permitted(p_i,p_s,p_actor,'evidence')),'ledger capability denied');
 RETURN r;
END$$;
CREATE FUNCTION finance_v2_review.fs09c_validate(p_action text,p jsonb) RETURNS boolean LANGUAGE sql SECURITY DEFINER SET search_path=pg_catalog,finance_v2_review,pg_temp AS $$
 SELECT validate_command_shape(p_action,p||jsonb_build_object('evidence','review-proof-placeholder'))
$$;
CREATE FUNCTION finance_v2_review.fs09c_match(p_i text,p_s text,p_actor name,p_request uuid,p_action text,p jsonb,p_digest text,p_ref text,p_rev bigint) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,finance_v2_review,pg_temp AS $$
 SELECT EXISTS(SELECT 1 FROM command_log c JOIN evidence_use u ON (u.i,u.s,u.actor,u.k)=(c.i,c.s,c.actor,c.k) JOIN evidence e ON (e.i,e.s,e.id)=(u.i,u.s,u.id) JOIN command_log v ON v.i=c.i AND v.s=c.s AND v.actor=c.actor AND v.k='fs09c:'||p_request::text||':evidence' WHERE c.i=p_i AND c.s=p_s AND c.actor=p_actor AND c.k='fs09c:'||p_request::text||':apply' AND c.action=p_action AND c.revision=p_rev AND c.payload=p||jsonb_build_object('evidence','fs09c:'||p_request::text) AND e.id='fs09c:'||p_request::text AND e.recorder=p_actor AND e.digest=p_digest AND e.ref=p_ref AND v.revision=p_rev-1 AND v.action='evidence' AND v.payload=jsonb_build_object('id',e.id,'digest',e.digest,'ref',e.ref))
$$;
CREATE FUNCTION finance_v2_review.fs09c_apply(p_i text,p_s text,p_actor name,p_request uuid,p_expected bigint,p_action text,p jsonb,p_digest text,p_ref text) RETURNS bigint
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,finance_v2_review,pg_temp AS $$
DECLARE r bigint; k text:='fs09c:'||p_request::text;
BEGIN
 PERFORM require_ok(p_action<>'report' AND fs09c_cap(p_action) IS NOT NULL AND NOT(p?'evidence'),'unsupported operational action');
 r:=fs09c_lock(p_i,p_s,p_actor,p_action);
 PERFORM require_ok(r=p_expected,'stale ledger revision');
 r:=fs09_worker(p_actor,p_i,p_s,k||':evidence',r,'evidence',jsonb_build_object('id',k,'digest',p_digest,'ref',p_ref));
 r:=fs09_worker(p_actor,p_i,p_s,k||':apply',r,p_action,p||jsonb_build_object('evidence',k));
 PERFORM reconcile(p_i); RETURN r;
END$$;
DO $derive$
DECLARE src text;
BEGIN
 SELECT pg_get_functiondef('finance_v2_review.report(text,text)'::regprocedure) INTO src;
 IF strpos(src,'finance_v2_review.report(p_i text')=0 OR strpos(src,'session_user')=0 THEN RAISE EXCEPTION 'report source drift'; END IF;
 src:=replace(src,'finance_v2_review.report(p_i text','finance_v2_review.fs09c_report(p_actor name,p_i text');
 src:=replace(src,'session_user','p_actor');
 EXECUTE src;
END $derive$;
REVOKE ALL ON FUNCTION fs09c_validate(text,jsonb),fs09c_match(text,text,name,uuid,text,jsonb,text,text,bigint),fs09c_cap(text),fs09c_lock(text,text,name,text),fs09c_apply(text,text,name,uuid,bigint,text,jsonb,text,text),fs09c_report(name,text,text) FROM PUBLIC,fs08_client,fs09_gateway;
GRANT EXECUTE ON FUNCTION fs09c_validate(text,jsonb),fs09c_match(text,text,name,uuid,text,jsonb,text,text,bigint),fs09c_cap(text),fs09c_lock(text,text,name,text),fs09c_apply(text,text,name,uuid,bigint,text,jsonb,text,text),fs09c_report(name,text,text) TO fs09_owner;
RESET ROLE;
SET LOCAL ROLE fs09_owner;
SET LOCAL search_path=pg_catalog,fs09_private,pg_temp;
CREATE TABLE fs09_private.operation_grant(i uuid,s uuid,actor uuid REFERENCES principal,action text NOT NULL,expires timestamptz NOT NULL,revoked boolean NOT NULL DEFAULT false,PRIMARY KEY(i,s,actor,action),FOREIGN KEY(i,s) REFERENCES scope);
CREATE TABLE fs09_private.operation_proof(i uuid,s uuid,id uuid,actor uuid REFERENCES principal,verifier uuid REFERENCES principal,verifier_session uuid NOT NULL,action text NOT NULL,payload jsonb NOT NULL,ref text NOT NULL CHECK(length(ref) BETWEEN 1 AND 200 AND ref=btrim(ref)),bytes bytea NOT NULL CHECK(octet_length(bytes) BETWEEN 1 AND 1048576),digest bytea GENERATED ALWAYS AS(sha256(bytes)) STORED,verified_at timestamptz NOT NULL,PRIMARY KEY(i,s,id),UNIQUE(i,id),UNIQUE(i,ref),UNIQUE(i,digest),FOREIGN KEY(i,s) REFERENCES scope,FOREIGN KEY(i,verifier_session,verifier) REFERENCES session(i,id,actor),CHECK(actor<>verifier));
CREATE TABLE fs09_private.operation_apply(i uuid,s uuid,request uuid,actor uuid REFERENCES principal,proof uuid NOT NULL,action text NOT NULL,payload jsonb NOT NULL,revision bigint NOT NULL,result jsonb NOT NULL,PRIMARY KEY(i,actor,request),UNIQUE(i,s,proof),FOREIGN KEY(i,s,proof) REFERENCES operation_proof);
DO $$DECLARE t text; BEGIN FOREACH t IN ARRAY ARRAY['operation_grant','operation_proof','operation_apply'] LOOP EXECUTE format('ALTER TABLE fs09_private.%I ENABLE ROW LEVEL SECURITY',t); EXECUTE format('ALTER TABLE fs09_private.%I FORCE ROW LEVEL SECURITY',t); EXECUTE format('CREATE POLICY owner_only ON fs09_private.%I TO fs09_owner USING(true) WITH CHECK(true)',t); IF t<>'operation_grant' THEN EXECUTE format('CREATE TRIGGER immutable_history BEFORE UPDATE OR DELETE ON fs09_private.%I FOR EACH ROW EXECUTE FUNCTION deny_mutation()',t); END IF; END LOOP; END$$;
CREATE FUNCTION fs09_private.operation_permitted(p_i uuid,p_s uuid,p_actor uuid,p_action text) RETURNS boolean LANGUAGE plpgsql SET search_path=pg_catalog,fs09_private,pg_temp AS $$
BEGIN PERFORM 1 FROM operation_grant g WHERE (g.i,g.s,g.actor,g.action)=(p_i,p_s,p_actor,p_action) AND NOT g.revoked AND g.expires>clock_timestamp() FOR SHARE; RETURN FOUND; END$$;
CREATE FUNCTION fs09_api.verify_operation(p_token text,p_mac text,p_i uuid,p_s uuid,p_id uuid,p_actor uuid,p_action text,p jsonb,p_ref text,p_hex text) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fs09_private,pg_temp AS $$
DECLARE c jsonb; v uuid; m ledger_scope_map%ROWTYPE; a name;
BEGIN
 c:=auth_assertion(p_token,p_mac,p_i);
 PERFORM must(p_id IS NOT NULL AND p_actor IS NOT NULL AND finance_v2_review.fs09c_cap(p_action) IS NOT NULL AND p_action<>'report' AND jsonb_typeof(p)='object' AND NOT(p?'evidence') AND length(p::text)<=16000 AND p_hex ~ '^[0-9a-f]+$' AND length(p_hex) BETWEEN 2 AND 2097152 AND length(p_hex)%2=0,'invalid operational proof');
 SELECT * INTO STRICT m FROM ledger_scope_map WHERE (i,s)=(p_i,p_s);
 SELECT legacy_actor INTO STRICT a FROM ledger_actor_map WHERE i=p_i AND actor=p_actor;
 -- Both systems use ledger -> review control -> grant/session lock order.
 PERFORM finance_v2_review.fs09c_lock(m.legacy_i,m.legacy_s,a,p_action);
 PERFORM 1 FROM institution WHERE id=p_i FOR UPDATE;
 v:=fresh_actor(c,p_i,p_s,'verify');
 PERFORM finance_v2_review.fs09c_lock(m.legacy_i,m.legacy_s,a,p_action);
 PERFORM finance_v2_review.fs09c_validate(p_action,p);
 PERFORM must(v<>p_actor AND operation_permitted(p_i,p_s,p_actor,p_action),'independent verifier and action grant required');
 INSERT INTO operation_proof(i,s,id,actor,verifier,verifier_session,action,payload,ref,bytes,verified_at) VALUES(p_i,p_s,p_id,p_actor,v,(c->>'sid')::uuid,p_action,p,p_ref,decode(p_hex,'hex'),clock_timestamp());
 RETURN p_id::text;
END$$;
CREATE FUNCTION fs09_private.assert_operation_log(p_i uuid,p_s uuid) RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog,fs09_private,pg_temp AS $$
BEGIN
 PERFORM must(NOT EXISTS(SELECT 1 FROM operation_apply o JOIN operation_proof q ON (q.i,q.s,q.id)=(o.i,o.s,o.proof) LEFT JOIN ledger_scope_map m ON (m.i,m.s)=(o.i,o.s) LEFT JOIN ledger_actor_map a ON (a.i,a.actor)=(o.i,o.actor) WHERE o.i=p_i AND o.s=p_s AND (m.legacy_i IS NULL OR a.legacy_actor IS NULL OR (q.actor,q.action,q.payload) IS DISTINCT FROM (o.actor,o.action,o.payload) OR NOT finance_v2_review.fs09c_match(m.legacy_i,m.legacy_s,a.legacy_actor,o.request,o.action,o.payload,encode(q.digest,'hex'),q.ref,o.revision))),'operational ledger linkage mismatch');
END$$;
CREATE FUNCTION fs09_api.apply_operation(p_token text,p_mac text,p_i uuid,p_s uuid,p_request uuid,p_expected bigint,p_action text,p jsonb,p_proof uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fs09_private,pg_temp AS $$
DECLARE c jsonb; a uuid; la name; m ledger_scope_map%ROWTYPE; q operation_proof%ROWTYPE; old operation_apply%ROWTYPE; r bigint; result jsonb;
BEGIN
 c:=auth_assertion(p_token,p_mac,p_i); a:=(c->>'sub')::uuid;
 PERFORM must(p_request IS NOT NULL AND p_expected>=0 AND finance_v2_review.fs09c_cap(p_action) IS NOT NULL AND p_action<>'report' AND jsonb_typeof(p)='object' AND NOT(p?'evidence') AND length(p::text)<=16000,'invalid operational command');
 SELECT * INTO STRICT m FROM ledger_scope_map WHERE (i,s)=(p_i,p_s); SELECT legacy_actor INTO STRICT la FROM ledger_actor_map WHERE i=p_i AND actor=a;
 r:=finance_v2_review.fs09c_lock(m.legacy_i,m.legacy_s,la,p_action);
 PERFORM 1 FROM institution WHERE id=p_i FOR UPDATE;
 a:=fresh_actor(c,p_i,p_s,'stage'); PERFORM must(operation_permitted(p_i,p_s,a,p_action),'action grant denied');
 r:=finance_v2_review.fs09c_lock(m.legacy_i,m.legacy_s,la,p_action);
 SELECT * INTO STRICT q FROM operation_proof WHERE (i,s,id)=(p_i,p_s,p_proof);
 PERFORM must((q.actor,q.action,q.payload)=(a,p_action,p) AND q.verifier<>a,'operational evidence binding mismatch');
 PERFORM 1 FROM session se JOIN principal pr ON pr.id=se.actor JOIN grant_row g ON g.i=se.i AND g.s=p_s AND g.actor=se.actor AND g.cap='verify' WHERE se.i=p_i AND se.id=q.verifier_session AND se.actor=q.verifier AND NOT se.revoked AND pr.active AND se.expires>clock_timestamp() AND NOT g.revoked AND g.expires>clock_timestamp() FOR SHARE OF se,pr,g;
 PERFORM must(FOUND,'verifier authority inactive');
 SELECT * INTO old FROM operation_apply WHERE (i,actor,request)=(p_i,a,p_request);
 IF FOUND THEN PERFORM must((old.s,old.action,old.payload,old.proof)=(p_s,p_action,p,p_proof),'operational replay conflict'); PERFORM assert_operation_log(p_i,p_s); RETURN old.result; END IF;
 PERFORM must(NOT EXISTS(SELECT 1 FROM scope sc WHERE (sc.i,sc.s)=(p_i,p_s) AND sc.held),'scope custody hold');
 PERFORM must(r=p_expected,'stale ledger revision');
 PERFORM must(NOT EXISTS(SELECT 1 FROM operation_apply WHERE (i,s,proof)=(p_i,p_s,p_proof)),'operational proof consumed');
 r:=finance_v2_review.fs09c_apply(m.legacy_i,m.legacy_s,la,p_request,r,p_action,p,encode(q.digest,'hex'),q.ref);
 result:=jsonb_build_object('review_only',true,'financial_write',false,'synthetic_ledger_write',true,'ledger_revision',r,'action',p_action);
 INSERT INTO operation_apply VALUES(p_i,p_s,p_request,a,p_proof,p_action,p,r,result); PERFORM assert_operation_log(p_i,p_s); RETURN result;
END$$;
CREATE FUNCTION fs09_api.operational_report(p_token text,p_mac text,p_i uuid,p_s uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fs09_private,pg_temp AS $$
DECLARE c jsonb; a uuid; la name; m ledger_scope_map%ROWTYPE; r bigint;
BEGIN c:=auth_assertion(p_token,p_mac,p_i); a:=(c->>'sub')::uuid;
 SELECT * INTO STRICT m FROM ledger_scope_map WHERE (i,s)=(p_i,p_s); SELECT legacy_actor INTO STRICT la FROM ledger_actor_map WHERE i=p_i AND actor=a;
 r:=finance_v2_review.fs09c_lock(m.legacy_i,m.legacy_s,la,'report'); PERFORM 1 FROM institution WHERE id=p_i FOR UPDATE;
 a:=fresh_actor(c,p_i,p_s,'report'); PERFORM must(operation_permitted(p_i,p_s,a,'report'),'action grant denied');
 r:=finance_v2_review.fs09c_lock(m.legacy_i,m.legacy_s,la,'report');
 PERFORM assert_operation_log(p_i,p_s);
 RETURN jsonb_build_object('review_only',true,'ledger_revision',r,'report',finance_v2_review.fs09c_report(la,m.legacy_i,m.legacy_s));
END$$;
REVOKE ALL ON ALL TABLES IN SCHEMA fs09_private FROM PUBLIC,fs09_gateway;
REVOKE ALL ON FUNCTION operation_permitted(uuid,uuid,uuid,text),fs09_api.verify_operation(text,text,uuid,uuid,uuid,uuid,text,jsonb,text,text),fs09_api.apply_operation(text,text,uuid,uuid,uuid,bigint,text,jsonb,uuid),fs09_api.operational_report(text,text,uuid,uuid) FROM PUBLIC,fs09_gateway;
GRANT EXECUTE ON FUNCTION fs09_api.verify_operation(text,text,uuid,uuid,uuid,uuid,text,jsonb,text,text),fs09_api.apply_operation(text,text,uuid,uuid,uuid,bigint,text,jsonb,uuid),fs09_api.operational_report(text,text,uuid,uuid) TO fs09_gateway;
COMMIT;
