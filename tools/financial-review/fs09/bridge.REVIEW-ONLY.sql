\set ON_ERROR_STOP on
-- Disposable-only narrow signed direct-pay integration; never an operational migration.
DO $$ BEGIN IF current_database()<>'lmr_fs08_disposable' OR inet_server_addr() IS NOT NULL OR current_setting('port')<>'55438' THEN RAISE EXCEPTION 'disposable only'; END IF; END $$;
BEGIN;
SET LOCAL ROLE fs08_owner;
SET LOCAL search_path=pg_catalog,finance_v2_review,pg_temp;
-- Derive a private worker from the pinned FS-08 command implementation without editing inherited files.
DO $derive$
DECLARE src text; patched text;
BEGIN
 SELECT pg_get_functiondef('finance_v2_review.execute_command(text,text,text,bigint,text,jsonb)'::regprocedure) INTO src;
 IF strpos(src,'finance_v2_review.execute_command(p_i text')=0 OR strpos(src,'a name:=session_user;')=0 OR strpos(src,'day date:=(transaction_timestamp() AT TIME ZONE ''Asia/Manila'')::date;')=0 OR strpos(src,' INSERT INTO command_log(i,actor,k,s,action,payload,revision) VALUES(p_i,a,p_k,p_s,p_action,p,rev);')=0 THEN RAISE EXCEPTION 'FS08 worker source drift'; END IF;
 patched:=replace(src,'finance_v2_review.execute_command(p_i text','finance_v2_review.fs09_worker(p_actor name, p_i text');
 patched:=replace(patched,'a name:=session_user;','a name:=p_actor;');
 patched:=replace(patched,'day date:=(transaction_timestamp() AT TIME ZONE ''Asia/Manila'')::date;','day date; now_at timestamptz;');
 patched:=replace(patched,' SELECT * INTO old FROM command_log WHERE i=p_i AND actor=a AND k=p_k;',' now_at:=clock_timestamp(); day:=(now_at AT TIME ZONE ''Asia/Manila'')::date; SELECT * INTO old FROM command_log WHERE i=p_i AND actor=a AND k=p_k;');
 patched:=replace(patched,' INSERT INTO command_log(i,actor,k,s,action,payload,revision) VALUES(p_i,a,p_k,p_s,p_action,p,rev);',' INSERT INTO command_log(i,actor,k,s,action,payload,revision,at) VALUES(p_i,a,p_k,p_s,p_action,p,rev,now_at);');
 IF patched=src OR strpos(patched,'a name:=session_user;')>0 OR strpos(patched,'now_at:=clock_timestamp();')=0 THEN RAISE EXCEPTION 'worker adaptation failed'; END IF;
 EXECUTE patched;
END $derive$;
CREATE FUNCTION finance_v2_review.lock_for_fs09(p_i text,p_s text,p_actor name) RETURNS bigint
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,finance_v2_review,pg_temp AS $$
DECLARE r bigint;
BEGIN
 -- Only the private bridge owner may call. Never lock capability before institution.
 PERFORM require_ok(EXISTS(SELECT 1 FROM capability c WHERE c.i=p_i AND c.s=p_s AND c.actor=p_actor AND c.cap='review' AND NOT c.revoked AND c.expires>clock_timestamp()),'ledger capability denied');
 SELECT revision INTO STRICT r FROM institution WHERE id=p_i FOR UPDATE;
 PERFORM require_ok(permitted(p_i,p_s,p_actor,'review') AND permitted(p_i,p_s,p_actor,'evidence'),'ledger capability denied'); RETURN r;
END$$;
CREATE FUNCTION finance_v2_review.apply_fs09_direct_pay(p_i text,p_s text,p_actor name,p_recorder name,p_issuer text,p_doc text,p_target text,p_amount bigint,p_issued date,p_digest text,p_ref text,p_request uuid,p_reason text,p_expected bigint) RETURNS bigint
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,finance_v2_review,pg_temp AS $$
DECLARE d document%ROWTYPE; e evidence%ROWTYPE; r bigint; key text:='fs09:'||p_request::text; proof_digest text;
BEGIN
 r:=lock_for_fs09(p_i,p_s,p_actor); PERFORM require_ok(r=p_expected,'stale ledger revision');
 SELECT * INTO STRICT d FROM document WHERE (i,s,id)=(p_i,p_s,p_doc);
 SELECT * INTO STRICT e FROM evidence WHERE (i,s,id)=(p_i,p_s,d.evidence_id);
 PERFORM require_ok(d.kind='direct_pay' AND d.target=p_target AND d.amount=p_amount AND d.issued=p_issued AND d.issuer=p_issuer AND d.recorder=p_recorder AND d.reviewer IS NULL AND e.recorder=p_recorder AND e.digest=p_digest AND e.ref=p_ref AND EXISTS(SELECT 1 FROM evidence_use u JOIN command_log c ON (c.i,c.s,c.actor,c.k)=(u.i,u.s,u.actor,u.k) WHERE (u.i,u.s,u.id)=(e.i,e.s,e.id) AND c.action='document' AND c.actor=p_recorder AND c.payload->>'id'=p_doc AND c.payload->>'evidence'=e.id AND c.payload->>'kind'='direct_pay' AND c.payload->>'target'=p_target AND c.payload->>'amount'=p_amount::text AND c.payload->>'issuer'=p_issuer AND c.payload->>'issued'=p_issued::text),'ledger documentary binding mismatch');
 proof_digest:=digest_json(jsonb_build_object('request',p_request,'actor',p_actor,'record_digest',p_digest,'document',p_doc,'target',p_target,'amount',p_amount::text,'reason',p_reason));
 r:=fs09_worker(p_actor,p_i,p_s,key||':evidence',r,'evidence',jsonb_build_object('id',key,'digest',proof_digest,'ref',key));
 r:=fs09_worker(p_actor,p_i,p_s,key||':review',r,'review_document',jsonb_build_object('id',p_doc,'evidence',key));
 PERFORM require_ok(EXISTS(SELECT 1 FROM direct_pay dp WHERE (dp.i,dp.s,dp.id)=(p_i,p_s,p_doc) AND dp.req=p_target AND dp.amount=p_amount AND dp.reviewer=p_actor),'ledger result mismatch');
 PERFORM reconcile(p_i); RETURN r;
END$$;
REVOKE ALL ON FUNCTION fs09_worker(name,text,text,text,bigint,text,jsonb),lock_for_fs09(text,text,name),apply_fs09_direct_pay(text,text,name,name,text,text,text,bigint,date,text,text,uuid,text,bigint) FROM PUBLIC,fs08_client,fs09_gateway;
GRANT USAGE ON SCHEMA finance_v2_review TO fs09_owner;
GRANT EXECUTE ON FUNCTION lock_for_fs09(text,text,name),apply_fs09_direct_pay(text,text,name,name,text,text,text,bigint,date,text,text,uuid,text,bigint) TO fs09_owner;
-- Combined harness does not expose the legacy command or report entrypoints.
REVOKE EXECUTE ON FUNCTION execute_command(text,text,text,bigint,text,jsonb),report(text,text) FROM fs08_client;
RESET ROLE;
SET LOCAL ROLE fs09_owner;
SET LOCAL search_path=pg_catalog,fs09_private,pg_temp;
CREATE TABLE fs09_private.ledger_scope_map(i uuid,s uuid,legacy_i text NOT NULL,legacy_s text NOT NULL,PRIMARY KEY(i,s),UNIQUE(legacy_i,legacy_s),FOREIGN KEY(i,s) REFERENCES scope);
CREATE TABLE fs09_private.ledger_actor_map(i uuid REFERENCES institution,actor uuid REFERENCES principal,legacy_actor name NOT NULL,PRIMARY KEY(i,actor),UNIQUE(i,legacy_actor));
CREATE TABLE fs09_private.ledger_apply_log(i uuid,s uuid,request uuid,actor uuid REFERENCES principal,doc uuid NOT NULL,reason text NOT NULL,ledger_revision bigint NOT NULL,review_revision bigint NOT NULL,result jsonb NOT NULL,PRIMARY KEY(i,actor,request),UNIQUE(i,s,doc),FOREIGN KEY(i,s,doc) REFERENCES document);
DO $$DECLARE t text; BEGIN FOREACH t IN ARRAY ARRAY['ledger_scope_map','ledger_actor_map','ledger_apply_log'] LOOP EXECUTE format('ALTER TABLE fs09_private.%I ENABLE ROW LEVEL SECURITY',t); EXECUTE format('ALTER TABLE fs09_private.%I FORCE ROW LEVEL SECURITY',t); EXECUTE format('CREATE POLICY owner_only ON fs09_private.%I TO fs09_owner USING(true) WITH CHECK(true)',t); EXECUTE format('CREATE TRIGGER immutable_history BEFORE UPDATE OR DELETE ON fs09_private.%I FOR EACH ROW EXECUTE FUNCTION fs09_private.deny_mutation()',t); END LOOP; END$$;
CREATE FUNCTION fs09_api.apply_direct_pay(p_token text,p_mac text,p_i uuid,p_s uuid,p_request uuid,p_expected_ledger bigint,p_expected_review bigint,p_doc uuid,p_reason text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fs09_private,pg_temp AS $$
DECLARE c jsonb; a uuid; la name; lr name; li name; map ledger_scope_map%ROWTYPE; prior ledger_apply_log%ROWTYPE; d document%ROWTYPE; ev evidence%ROWTYPE; vr verification%ROWTYPE; ledger_rev bigint; control_rev bigint; reviewed jsonb; result jsonb;
BEGIN
 PERFORM must(p_request IS NOT NULL AND p_doc IS NOT NULL AND p_expected_ledger>=0 AND p_expected_review>=0 AND length(btrim(p_reason)) BETWEEN 1 AND 1000 AND p_reason=btrim(p_reason),'invalid bridge envelope');
 c:=auth_assertion(p_token,p_mac,p_i); a:=(c->>'sub')::uuid;
 PERFORM must(EXISTS(SELECT 1 FROM grant_row g WHERE (g.i,g.s,g.actor,g.cap)=(p_i,p_s,a,'review'::capability) AND NOT g.revoked AND g.expires>clock_timestamp()),'scope or capability denied');
 SELECT * INTO STRICT map FROM ledger_scope_map WHERE (i,s)=(p_i,p_s); SELECT legacy_actor INTO STRICT la FROM ledger_actor_map WHERE i=p_i AND actor=a;
 -- One transaction: ledger lock first, review-control lock second, fresh authorization after both.
 ledger_rev:=finance_v2_review.lock_for_fs09(map.legacy_i,map.legacy_s,la);
 SELECT revision INTO STRICT control_rev FROM institution WHERE id=p_i FOR UPDATE;
 a:=fresh_actor(c,p_i,p_s,'review');
 -- Expiry can elapse while waiting for the documentary lock even when grant rows are locked.
 ledger_rev:=finance_v2_review.lock_for_fs09(map.legacy_i,map.legacy_s,la);
 SELECT * INTO prior FROM ledger_apply_log l WHERE (l.i,l.actor,l.request)=(p_i,a,p_request);
 IF FOUND THEN PERFORM must((prior.s,prior.doc,prior.reason)=(p_s,p_doc,p_reason),'bridge replay conflict'); RETURN prior.result; END IF;
 PERFORM must(ledger_rev=p_expected_ledger AND control_rev=p_expected_review,'stale bridge revision');
 SELECT * INTO STRICT d FROM document dd WHERE (dd.i,dd.s,dd.id)=(p_i,p_s,p_doc);
 SELECT * INTO STRICT ev FROM evidence ee WHERE (ee.i,ee.s,ee.id)=(p_i,p_s,d.evidence_id);
 SELECT * INTO STRICT vr FROM verification vv WHERE (vv.i,vv.s,vv.id)=(p_i,p_s,ev.id);
 PERFORM must(d.kind='direct_pay' AND (d.kind,d.target,d.amount,d.issuer,d.issued,d.recorder)=(ev.kind,ev.target,ev.amount,ev.issuer,ev.issued,ev.owner_id) AND vr.digest=ev.digest AND vr.binding_digest=evidence_binding(ev),'bridge evidence binding mismatch');
 SELECT legacy_actor INTO STRICT lr FROM ledger_actor_map WHERE i=p_i AND actor=d.recorder;
 SELECT legacy_actor INTO STRICT li FROM ledger_actor_map WHERE i=p_i AND actor=d.issuer;
 -- Accepted documentary disposition and authoritative FS-08 effects commit or roll back together.
 reviewed:=fs09_api.execute(p_token,p_mac,p_i,p_s,p_request,p_expected_review,'decide',jsonb_build_object('id',p_doc,'status','accepted','reason',p_reason));
 ledger_rev:=finance_v2_review.apply_fs09_direct_pay(map.legacy_i,map.legacy_s,la,lr,li::text,d.id::text,d.target::text,d.amount,d.issued,encode(ev.digest,'hex'),ev.ref,p_request,p_reason,p_expected_ledger);
 result:=jsonb_build_object('review_only',true,'synthetic_ledger_write',true,'financial_write',false,'ledger_revision',ledger_rev,'review_revision',(reviewed->>'revision')::bigint,'document',p_doc,'amount',d.amount::text);
 INSERT INTO ledger_apply_log VALUES(p_i,p_s,p_request,a,p_doc,p_reason,ledger_rev,(reviewed->>'revision')::bigint,result); RETURN result;
END$$;
REVOKE ALL ON ALL TABLES IN SCHEMA fs09_private FROM PUBLIC,fs09_gateway;
REVOKE ALL ON FUNCTION fs09_api.apply_direct_pay(text,text,uuid,uuid,uuid,bigint,bigint,uuid,text) FROM PUBLIC;
-- The combined proof only exposes the signed bridge. Other review commands were staged in fixtures before this install.
REVOKE EXECUTE ON FUNCTION fs09_api.execute(text,text,uuid,uuid,uuid,bigint,text,jsonb) FROM fs09_gateway;
GRANT EXECUTE ON FUNCTION fs09_api.apply_direct_pay(text,text,uuid,uuid,uuid,bigint,bigint,uuid,text) TO fs09_gateway;
COMMIT;
