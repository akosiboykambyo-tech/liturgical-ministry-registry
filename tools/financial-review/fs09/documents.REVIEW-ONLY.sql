\set ON_ERROR_STOP on
-- FS09C documentary bridge, disposable review only.
DO $$ BEGIN IF current_database()<>'lmr_fs08_disposable' OR inet_server_addr() IS NOT NULL OR current_setting('port')<>'55438' THEN RAISE EXCEPTION 'disposable only'; END IF; END $$;
BEGIN;
SET LOCAL ROLE fs08_owner;
SET LOCAL search_path=pg_catalog,finance_v2_review,pg_temp;
CREATE TABLE finance_v2_review.document_nonfinancial(i text,s text,doc text,actor name NOT NULL,status text NOT NULL CHECK(status IN ('rejected','cancelled')),reason text NOT NULL,revision bigint NOT NULL,PRIMARY KEY(i,s,doc),UNIQUE(i,revision),FOREIGN KEY(i,revision) REFERENCES command_log(i,revision),FOREIGN KEY(i,s,doc) REFERENCES document);
CREATE TRIGGER immutable_history BEFORE UPDATE OR DELETE ON document_nonfinancial FOR EACH ROW EXECUTE FUNCTION immutable();
-- Preserve the audited worker; derive only the explicit terminal-document guards.
DO $patch$
DECLARE src text; old text; revised text;
BEGIN
 SELECT pg_get_functiondef('finance_v2_review.fs09_worker(name,text,text,text,bigint,text,jsonb)'::regprocedure) INTO src;
 old:='SELECT * INTO STRICT doc FROM document WHERE i=p_i AND s=p_s AND id=t; PERFORM 1 FROM appointment';
 IF strpos(src,old)=0 THEN RAISE EXCEPTION 'worker review source drift'; END IF;
 revised:=replace(src,old,'SELECT * INTO STRICT doc FROM document WHERE i=p_i AND s=p_s AND id=t; PERFORM require_ok(NOT EXISTS(SELECT 1 FROM document_nonfinancial n WHERE (n.i,n.s,n.doc)=(p_i,p_s,t)),''terminal documentary record''); PERFORM 1 FROM appointment');
 old:='AND d.kind IN (''authorize'',''release'',''direct_pay'') AND d.reviewer IS NULL)';
 IF strpos(revised,old)=0 THEN RAISE EXCEPTION 'worker close source drift'; END IF;
 revised:=replace(revised,old,'AND d.kind IN (''authorize'',''release'',''direct_pay'') AND d.reviewer IS NULL AND NOT EXISTS(SELECT 1 FROM document_nonfinancial n WHERE (n.i,n.s,n.doc)=(d.i,d.s,d.id)))');
 old:='doc.kind=''release'' AND doc.reviewer IS NULL AND doc.recorder<>a';
 IF strpos(revised,old)=0 THEN RAISE EXCEPTION 'worker attest source drift'; END IF;
 revised:=replace(revised,old,old||' AND NOT EXISTS(SELECT 1 FROM document_nonfinancial n WHERE (n.i,n.s,n.doc)=(p_i,p_s,t))');
 EXECUTE revised;
END $patch$;
CREATE FUNCTION finance_v2_review.fs09d_lock(p_i text) RETURNS bigint LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,finance_v2_review,pg_temp AS $$DECLARE r bigint; BEGIN SELECT revision INTO STRICT r FROM institution WHERE id=p_i FOR UPDATE; RETURN r; END$$;
CREATE FUNCTION finance_v2_review.fs09d_authorize(p_i text,p_s text,p_actor name,p_action text,p_status text) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,finance_v2_review,pg_temp AS $$
BEGIN
 PERFORM require_ok(permitted(p_i,p_s,p_actor,'evidence') AND (p_action IN ('stage','verify') OR (p_action IN ('record','cancel') AND permitted(p_i,p_s,p_actor,'record')) OR (p_action='decide' AND permitted(p_i,p_s,p_actor,'review'))),'ledger documentary capability denied'); RETURN true;
END$$;
CREATE FUNCTION finance_v2_review.fs09d_packet(p_i text,p_s text,p_kind text,p_target text) RETURNS text LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path=pg_catalog,finance_v2_review,pg_temp AS $$
DECLARE r remittance%ROWTYPE;
BEGIN
 CASE p_kind
 WHEN 'ack' THEN SELECT * INTO STRICT r FROM remittance WHERE (i,s,id)=(p_i,p_s,p_target);
 WHEN 'validate' THEN SELECT b.* INTO STRICT r FROM remittance b JOIN remittance_item m ON (m.i,m.s,m.batch)=(b.i,b.s,b.id) WHERE (m.i,m.s,m.receipt_id)=(p_i,p_s,p_target);
 WHEN 'resolve' THEN SELECT b.* INTO STRICT r FROM remittance b JOIN discrepancy d ON (d.i,d.s,d.batch)=(b.i,b.s,b.id) WHERE (d.i,d.s,d.id)=(p_i,p_s,p_target);
 ELSE RETURN NULL; END CASE;
 PERFORM require_ok(r.packet_digest=packet(p_i,p_s,r.id),'packet integrity mismatch'); RETURN r.packet_digest;
END$$;
CREATE FUNCTION finance_v2_review.fs09d_bound(p_i text,p_s text,p_doc text,p_recorder name,p_kind text,p_target text,p_amount bigint,p_issuer text,p_issued date,p_digest text,p_ref text,p_packet text) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,finance_v2_review,pg_temp AS $$
 SELECT EXISTS(SELECT 1 FROM document d JOIN evidence e ON (e.i,e.s,e.id)=(d.i,d.s,d.evidence_id) JOIN evidence_use u ON (u.i,u.s,u.id)=(e.i,e.s,e.id) JOIN command_log c ON (c.i,c.s,c.actor,c.k)=(u.i,u.s,u.actor,u.k)
 WHERE (d.i,d.s,d.id)=(p_i,p_s,p_doc) AND (d.recorder,d.kind,d.target,d.amount,d.issuer,d.issued)=(p_recorder,p_kind,p_target,p_amount,p_issuer,p_issued) AND d.packet_digest IS NOT DISTINCT FROM p_packet AND (e.recorder,e.digest,e.ref)=(p_recorder,p_digest,p_ref) AND c.action='document' AND c.actor=p_recorder AND c.payload->>'id'=p_doc AND c.payload->>'evidence'=e.id AND c.payload->>'kind'=p_kind AND c.payload->>'target'=p_target AND c.payload->>'amount'=p_amount::text AND c.payload->>'issuer'=p_issuer AND c.payload->>'issued'=p_issued::text AND (c.payload->>'packet') IS NOT DISTINCT FROM p_packet)
$$;
CREATE FUNCTION finance_v2_review.fs09d_record(p_i text,p_s text,p_actor name,p_req uuid,p_expected bigint,p_doc text,p_kind text,p_target text,p_amount bigint,p_issuer text,p_issued date,p_digest text,p_ref text,p_packet text) RETURNS bigint
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,finance_v2_review,pg_temp AS $$
DECLARE r bigint; k text:='fs09d:'||p_req::text; p jsonb;
BEGIN
 r:=fs09d_lock(p_i); PERFORM require_ok(r=p_expected AND permitted(p_i,p_s,p_actor,'record') AND permitted(p_i,p_s,p_actor,'evidence'),'ledger record denied');
 PERFORM require_ok(fs09d_packet(p_i,p_s,p_kind,p_target) IS NOT DISTINCT FROM p_packet,'ledger packet mismatch');
 r:=fs09_worker(p_actor,p_i,p_s,k||':evidence',r,'evidence',jsonb_build_object('id',k,'digest',p_digest,'ref',p_ref));
 p:=jsonb_build_object('id',p_doc,'evidence',k,'kind',p_kind,'target',p_target,'amount',p_amount::text,'issuer',p_issuer,'issued',p_issued::text);
 IF p_packet IS NOT NULL THEN p:=p||jsonb_build_object('packet',p_packet); END IF;
 r:=fs09_worker(p_actor,p_i,p_s,k||':record',r,'document',p);
 PERFORM require_ok(fs09d_bound(p_i,p_s,p_doc,p_actor,p_kind,p_target,p_amount,p_issuer,p_issued,p_digest,p_ref,p_packet),'ledger documentary binding mismatch'); PERFORM reconcile(p_i); RETURN r;
END$$;
CREATE FUNCTION finance_v2_review.fs09d_decide(p_i text,p_s text,p_actor name,p_req uuid,p_expected bigint,p_doc text,p_status text,p_reason text,p_digest text,p_packet text) RETURNS bigint
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,finance_v2_review,pg_temp AS $$
DECLARE r bigint; d document%ROWTYPE; k text:='fs09d:'||p_req::text; dg text;
BEGIN
 r:=fs09d_lock(p_i); PERFORM require_ok(r=p_expected,'stale ledger revision'); SELECT * INTO STRICT d FROM document WHERE (i,s,id)=(p_i,p_s,p_doc);
 PERFORM require_ok(d.reviewer IS NULL AND d.packet_digest IS NOT DISTINCT FROM p_packet AND NOT EXISTS(SELECT 1 FROM document_nonfinancial n WHERE (n.i,n.s,n.doc)=(p_i,p_s,p_doc)),'terminal documentary record');
 IF p_status='accepted' THEN
  PERFORM require_ok(permitted(p_i,p_s,p_actor,'review') AND permitted(p_i,p_s,p_actor,'evidence') AND fs09d_packet(p_i,p_s,d.kind,d.target) IS NOT DISTINCT FROM p_packet,'ledger review denied or packet mismatch');
  dg:=digest_json(jsonb_build_object('request',p_req,'actor',p_actor,'document',p_doc,'source_digest',p_digest,'packet',p_packet,'reason',p_reason));
  r:=fs09_worker(p_actor,p_i,p_s,k||':evidence',r,'evidence',jsonb_build_object('id',k,'digest',dg,'ref',k));
  r:=fs09_worker(p_actor,p_i,p_s,k||':review',r,'review_document',jsonb_build_object('id',p_doc,'evidence',k));
 ELSE
  PERFORM require_ok((p_status='cancelled' AND d.recorder=p_actor AND permitted(p_i,p_s,p_actor,'record')) OR (p_status='rejected' AND d.recorder<>p_actor AND permitted(p_i,p_s,p_actor,'review')),'ledger disposition denied');
  PERFORM require_ok(NOT EXISTS(SELECT 1 FROM release_attestation a WHERE (a.i,a.s,a.doc)=(p_i,p_s,p_doc)),'confirmed receipt requires exception review');
  PERFORM require_ok(permitted(p_i,p_s,p_actor,'evidence'),'ledger evidence denied');
  dg:=digest_json(jsonb_build_object('request',p_req,'actor',p_actor,'document',p_doc,'source_digest',p_digest,'packet',p_packet,'reason',p_reason,'status',p_status));
  r:=fs09_worker(p_actor,p_i,p_s,k||':evidence',r,'evidence',jsonb_build_object('id',k,'digest',dg,'ref',k));
  r:=r+1;
  INSERT INTO command_log(i,actor,k,s,action,payload,revision,at) VALUES(p_i,p_actor,k||':terminal',p_s,'document_terminal',jsonb_build_object('id',p_doc,'status',p_status,'reason',p_reason,'evidence',k),r,clock_timestamp());
  PERFORM consume(p_i,p_s,k,p_actor,k||':terminal');
  INSERT INTO document_nonfinancial VALUES(p_i,p_s,p_doc,p_actor,p_status,p_reason,r);
  UPDATE institution SET revision=r WHERE id=p_i;
 END IF;
 PERFORM reconcile(p_i); RETURN r;
END$$;
CREATE FUNCTION finance_v2_review.fs09d_decision_actor(p_i text,p_s text,p_doc text) RETURNS name LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,finance_v2_review,pg_temp AS $$
 SELECT coalesce(d.reviewer,n.actor) FROM document d LEFT JOIN document_nonfinancial n ON (n.i,n.s,n.doc)=(d.i,d.s,d.id) WHERE (d.i,d.s,d.id)=(p_i,p_s,p_doc)
$$;
CREATE FUNCTION finance_v2_review.fs09d_disposition(p_i text,p_s text,p_doc text) RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path=pg_catalog,finance_v2_review,pg_temp AS $$
 SELECT CASE WHEN d.reviewer IS NOT NULL AND n.doc IS NOT NULL THEN 'inconsistent' WHEN d.reviewer IS NOT NULL THEN 'accepted' WHEN n.doc IS NOT NULL AND NOT EXISTS(SELECT 1 FROM command_log c WHERE c.i=n.i AND c.s=n.s AND c.revision=n.revision AND c.actor=n.actor AND c.action='document_terminal' AND c.payload->>'id'=n.doc AND c.payload->>'status'=n.status AND c.payload->>'reason'=n.reason) THEN 'inconsistent' ELSE coalesce(n.status,'pending') END FROM document d LEFT JOIN document_nonfinancial n ON (n.i,n.s,n.doc)=(d.i,d.s,d.id) WHERE (d.i,d.s,d.id)=(p_i,p_s,p_doc)
$$;
-- Extend the operational allowlist only for release attestation; the control-plane guard below is mandatory.
DO $cap$
DECLARE src text;
BEGIN
 SELECT pg_get_functiondef('finance_v2_review.fs09c_cap(text)'::regprocedure) INTO src;
 IF strpos(src,'WHEN ''expense'' THEN ''expense''')=0 THEN RAISE EXCEPTION 'operational capability source drift'; END IF;
 EXECUTE replace(src,'WHEN ''expense'' THEN ''expense''','WHEN ''attest'' THEN ''expense'' WHEN ''expense'' THEN ''expense''');
END $cap$;
REVOKE ALL ON TABLE document_nonfinancial FROM PUBLIC,fs08_client,fs09_gateway;
REVOKE ALL ON FUNCTION fs09d_decision_actor(text,text,text),fs09d_authorize(text,text,name,text,text),fs09d_lock(text),fs09d_packet(text,text,text,text),fs09d_bound(text,text,text,name,text,text,bigint,text,date,text,text,text),fs09d_record(text,text,name,uuid,bigint,text,text,text,bigint,text,date,text,text,text),fs09d_decide(text,text,name,uuid,bigint,text,text,text,text,text),fs09d_disposition(text,text,text) FROM PUBLIC,fs08_client,fs09_gateway;
GRANT EXECUTE ON FUNCTION fs09d_decision_actor(text,text,text),fs09d_authorize(text,text,name,text,text),fs09d_lock(text),fs09d_packet(text,text,text,text),fs09d_bound(text,text,text,name,text,text,bigint,text,date,text,text,text),fs09d_record(text,text,name,uuid,bigint,text,text,text,bigint,text,date,text,text,text),fs09d_decide(text,text,name,uuid,bigint,text,text,text,text,text),fs09d_disposition(text,text,text) TO fs09_owner;
RESET ROLE;
SET LOCAL ROLE fs09_owner;
SET LOCAL search_path=pg_catalog,fs09_private,pg_temp;
CREATE TABLE fs09_private.document_grant(i uuid,s uuid,actor uuid REFERENCES principal,kind doc_kind,action text,expires timestamptz NOT NULL,revoked boolean NOT NULL DEFAULT false,PRIMARY KEY(i,s,actor,kind,action),FOREIGN KEY(i,s) REFERENCES scope);
CREATE TABLE fs09_private.evidence_packet(i uuid,s uuid,evidence_id uuid,packet text,PRIMARY KEY(i,s,evidence_id),FOREIGN KEY(i,s,evidence_id) REFERENCES evidence,CHECK(packet IS NULL OR packet ~ '^[0-9a-f]{64}$'));
CREATE TABLE fs09_private.packet_verification(i uuid,s uuid,evidence_id uuid,verifier uuid REFERENCES principal,packet text,PRIMARY KEY(i,s,evidence_id),FOREIGN KEY(i,s,evidence_id) REFERENCES evidence_packet);
CREATE TABLE fs09_private.document_event(i uuid,s uuid,actor uuid REFERENCES principal,request uuid,action text,payload jsonb NOT NULL,packet text,result jsonb NOT NULL,PRIMARY KEY(i,actor,request),FOREIGN KEY(i,s) REFERENCES scope);
DO $$DECLARE t text; BEGIN FOREACH t IN ARRAY ARRAY['document_grant','evidence_packet','packet_verification','document_event'] LOOP EXECUTE format('ALTER TABLE fs09_private.%I ENABLE ROW LEVEL SECURITY',t); EXECUTE format('ALTER TABLE fs09_private.%I FORCE ROW LEVEL SECURITY',t); EXECUTE format('CREATE POLICY owner_only ON fs09_private.%I TO fs09_owner USING(true) WITH CHECK(true)',t); IF t<>'document_grant' THEN EXECUTE format('CREATE TRIGGER immutable_history BEFORE UPDATE OR DELETE ON fs09_private.%I FOR EACH ROW EXECUTE FUNCTION deny_mutation()',t); END IF; END LOOP; END$$;
CREATE FUNCTION fs09_private.doc_permitted(p_i uuid,p_s uuid,p_a uuid,p_kind doc_kind,p_action text) RETURNS boolean LANGUAGE plpgsql SET search_path=pg_catalog,fs09_private,pg_temp AS $$
BEGIN PERFORM 1 FROM document_grant g WHERE (g.i,g.s,g.actor,g.kind,g.action)=(p_i,p_s,p_a,p_kind,p_action) AND NOT g.revoked AND g.expires>clock_timestamp() FOR SHARE; RETURN FOUND; END$$;
CREATE FUNCTION fs09_private.assert_document_log(p_i uuid,p_s uuid) RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog,fs09_private,pg_temp AS $$
BEGIN
 PERFORM must(NOT EXISTS(SELECT 1 FROM document d JOIN evidence e ON (e.i,e.s,e.id)=(d.i,d.s,d.evidence_id) JOIN evidence_packet ep ON (ep.i,ep.s,ep.evidence_id)=(e.i,e.s,e.id) LEFT JOIN packet_verification pv ON (pv.i,pv.s,pv.evidence_id)=(ep.i,ep.s,ep.evidence_id) LEFT JOIN verification v ON (v.i,v.s,v.id)=(e.i,e.s,e.id) LEFT JOIN ledger_scope_map m ON (m.i,m.s)=(d.i,d.s) LEFT JOIN ledger_actor_map rec ON (rec.i,rec.actor)=(d.i,d.recorder) LEFT JOIN ledger_actor_map iss ON (iss.i,iss.actor)=(d.i,d.issuer) LEFT JOIN disposition ds ON (ds.i,ds.s,ds.doc)=(d.i,d.s,d.id) LEFT JOIN ledger_actor_map dec ON (dec.i,dec.actor)=(d.i,ds.actor)
 WHERE d.i=p_i AND d.s=p_s AND (pv.verifier IS DISTINCT FROM v.verifier OR v.binding_digest IS DISTINCT FROM evidence_binding(e) OR pv.packet IS DISTINCT FROM ep.packet OR (d.recorder,d.kind,d.target,d.amount,d.issuer,d.issued) IS DISTINCT FROM (e.owner_id,e.kind,e.target,e.amount,e.issuer,e.issued) OR NOT coalesce(finance_v2_review.fs09d_bound(m.legacy_i,m.legacy_s,d.id::text,rec.legacy_actor,d.kind::text,d.target::text,d.amount,iss.legacy_actor::text,d.issued,encode(e.digest,'hex'),e.ref,ep.packet),false) OR finance_v2_review.fs09d_disposition(m.legacy_i,m.legacy_s,d.id::text) IS DISTINCT FROM coalesce(ds.status::text,'pending') OR finance_v2_review.fs09d_decision_actor(m.legacy_i,m.legacy_s,d.id::text) IS DISTINCT FROM dec.legacy_actor)),'integrated documentary linkage mismatch');
END$$;
CREATE FUNCTION fs09_api.document_command(p_token text,p_mac text,p_i uuid,p_s uuid,p_request uuid,p_expected_ledger bigint,p_expected_control bigint,p_action text,p jsonb,p_packet text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fs09_private,pg_temp AS $$
DECLARE c jsonb; a uuid; la name; lr name; li name; m ledger_scope_map%ROWTYPE; ev evidence%ROWTYPE; d document%ROWTYPE; ep evidence_packet%ROWTYPE; pv packet_verification%ROWTYPE; vr verification%ROWTYPE; prior document_event%ROWTYPE; need capability; k doc_kind; target uuid; eid uuid; docid uuid; r bigint; cr bigint; reviewed jsonb; logged jsonb; status text; result jsonb;
BEGIN
 PERFORM must(p_action IN ('stage','verify','record','decide','cancel') AND p_request IS NOT NULL AND p_expected_ledger>=0 AND p_expected_control>=0,'unsupported documentary command');
 c:=auth_assertion(p_token,p_mac,p_i); a:=(c->>'sub')::uuid; need:=validate_shape(p_action,p);
 PERFORM must(EXISTS(SELECT 1 FROM grant_row g WHERE (g.i,g.s,g.actor,g.cap)=(p_i,p_s,a,need) AND NOT g.revoked AND g.expires>clock_timestamp()),'scope or capability denied');
 SELECT * INTO STRICT m FROM ledger_scope_map WHERE (i,s)=(p_i,p_s); SELECT legacy_actor INTO STRICT la FROM ledger_actor_map WHERE i=p_i AND actor=a;
 r:=finance_v2_review.fs09d_lock(m.legacy_i); SELECT revision INTO STRICT cr FROM institution WHERE id=p_i FOR UPDATE;
 a:=fresh_actor(c,p_i,p_s,need);
 IF p_action='stage' THEN k:=(p->>'kind')::doc_kind; target:=(p->>'target')::uuid; eid:=(p->>'id')::uuid;
 ELSIF p_action IN ('verify','record') THEN eid:=CASE WHEN p_action='verify' THEN (p->>'id')::uuid ELSE (p->>'evidence')::uuid END; SELECT * INTO STRICT ev FROM evidence WHERE (i,s,id)=(p_i,p_s,eid); k:=ev.kind; target:=ev.target;
 ELSE docid:=(p->>'id')::uuid; SELECT * INTO STRICT d FROM document WHERE (i,s,id)=(p_i,p_s,docid); eid:=d.evidence_id; SELECT * INTO STRICT ev FROM evidence WHERE (i,s,id)=(p_i,p_s,eid); k:=d.kind; target:=d.target; END IF;
 PERFORM must(doc_permitted(p_i,p_s,a,k,p_action),'document action grant denied');
 PERFORM finance_v2_review.fs09d_authorize(m.legacy_i,m.legacy_s,la,p_action,p->>'status');
 PERFORM must(finance_v2_review.fs09d_packet(m.legacy_i,m.legacy_s,k::text,target::text) IS NOT DISTINCT FROM p_packet,'document packet mismatch');
 logged:=CASE WHEN p_action='stage' THEN (p-'content_hex')||jsonb_build_object('content_sha256',encode(sha256(decode(p->>'content_hex','hex')),'hex')) ELSE p END;
 IF p_action<>'stage' THEN SELECT * INTO STRICT ep FROM evidence_packet WHERE (i,s,evidence_id)=(p_i,p_s,eid); PERFORM must(ep.packet IS NOT DISTINCT FROM p_packet,'evidence packet mismatch'); END IF;
 IF p_action IN ('record','decide','cancel') THEN
 SELECT * INTO STRICT pv FROM packet_verification WHERE (i,s,evidence_id)=(p_i,p_s,eid);
 SELECT * INTO STRICT vr FROM verification WHERE (i,s,id)=(p_i,p_s,eid);
 PERFORM must(pv.verifier=vr.verifier AND pv.packet IS NOT DISTINCT FROM p_packet AND vr.digest=ev.digest AND vr.binding_digest=evidence_binding(ev),'document verification mismatch');
 PERFORM 1 FROM command_log c0 JOIN session se ON (se.i,se.id,se.actor)=(c0.i,c0.session_id,c0.actor) JOIN principal pr ON pr.id=se.actor JOIN grant_row g ON (g.i,g.s,g.actor,g.cap)=(c0.i,c0.s,c0.actor,'verify'::capability) WHERE c0.i=p_i AND c0.s=p_s AND c0.revision=vr.revision AND c0.action='verify' AND c0.actor=vr.verifier AND NOT se.revoked AND se.expires>clock_timestamp() AND pr.active AND NOT g.revoked AND g.expires>clock_timestamp() FOR SHARE OF se,pr,g;
 PERFORM must(FOUND AND doc_permitted(p_i,p_s,vr.verifier,k,'verify'),'document verifier authority inactive');
 END IF;
 IF p_action IN ('decide','cancel') THEN
 SELECT legacy_actor INTO STRICT lr FROM ledger_actor_map WHERE i=p_i AND actor=d.recorder; SELECT legacy_actor INTO STRICT li FROM ledger_actor_map WHERE i=p_i AND actor=d.issuer;
 PERFORM must(finance_v2_review.fs09d_bound(m.legacy_i,m.legacy_s,d.id::text,lr,d.kind::text,d.target::text,d.amount,li::text,d.issued,encode(ev.digest,'hex'),ev.ref,p_packet),'ledger documentary binding mismatch');
 END IF;
 SELECT * INTO prior FROM document_event WHERE (i,actor,request)=(p_i,a,p_request);
 IF FOUND THEN PERFORM must((prior.s,prior.action,prior.payload)=(p_s,p_action,logged) AND prior.packet IS NOT DISTINCT FROM p_packet,'document replay conflict'); PERFORM assert_document_log(p_i,p_s); RETURN prior.result; END IF;
 PERFORM must(r=p_expected_ledger AND cr=p_expected_control,'stale documentary revision');
 IF p_action='decide' AND p->>'status'='accepted' THEN PERFORM must(NOT EXISTS(SELECT 1 FROM scope sc WHERE (sc.i,sc.s)=(p_i,p_s) AND sc.held),'scope custody hold'); END IF;
 reviewed:=fs09_api.execute(p_token,p_mac,p_i,p_s,p_request,cr,p_action,p);
 CASE p_action
 WHEN 'stage' THEN INSERT INTO evidence_packet VALUES(p_i,p_s,eid,p_packet);
 WHEN 'verify' THEN INSERT INTO packet_verification VALUES(p_i,p_s,eid,a,p_packet);
 WHEN 'record' THEN
 SELECT * INTO STRICT d FROM document WHERE (i,s,id)=(p_i,p_s,(p->>'id')::uuid);
 SELECT legacy_actor INTO STRICT li FROM ledger_actor_map WHERE i=p_i AND actor=d.issuer;
 r:=finance_v2_review.fs09d_record(m.legacy_i,m.legacy_s,la,p_request,r,d.id::text,d.kind::text,d.target::text,d.amount,li::text,d.issued,encode(ev.digest,'hex'),ev.ref,p_packet);
 WHEN 'decide','cancel' THEN
 status:=CASE WHEN p_action='cancel' THEN 'cancelled' ELSE p->>'status' END;
 r:=finance_v2_review.fs09d_decide(m.legacy_i,m.legacy_s,la,p_request,r,d.id::text,status,p->>'reason',encode(ev.digest,'hex'),p_packet);
 PERFORM must(finance_v2_review.fs09d_disposition(m.legacy_i,m.legacy_s,d.id::text)=status,'ledger documentary disposition mismatch');
 END CASE;
 result:=jsonb_build_object('review_only',true,'financial_write',false,'ledger_revision',r,'review_revision',(reviewed->>'revision')::bigint,'action',p_action);
 INSERT INTO document_event VALUES(p_i,p_s,a,p_request,p_action,logged,p_packet,result); PERFORM assert_document_log(p_i,p_s); RETURN result;
END$$;
-- Attestation must be an integrated, still-pending release with canonical separation of duties.
DO $guard$
DECLARE src text; old text;
BEGIN
 SELECT pg_get_functiondef('fs09_api.apply_operation(text,text,uuid,uuid,uuid,bigint,text,jsonb,uuid)'::regprocedure) INTO src;
 old:=' PERFORM must(r=p_expected,''stale ledger revision'');';
 IF strpos(src,old)=0 THEN RAISE EXCEPTION 'operation guard drift'; END IF;
 EXECUTE replace(src,old,old||' IF p_action=''attest'' THEN PERFORM must(EXISTS(SELECT 1 FROM document d JOIN evidence_packet ep ON (ep.i,ep.s,ep.evidence_id)=(d.i,d.s,d.evidence_id) WHERE (d.i,d.s,d.id)=(p_i,p_s,(p->>''id'')::uuid) AND d.kind=''release'' AND d.recorder<>a AND d.issuer<>a AND NOT EXISTS(SELECT 1 FROM disposition ds WHERE (ds.i,ds.s,ds.doc)=(d.i,d.s,d.id))),''pending integrated release required''); END IF;');
END $guard$;
DO $report$
DECLARE src text;
BEGIN
 SELECT pg_get_functiondef('fs09_api.operational_report(text,text,uuid,uuid)'::regprocedure) INTO src;
 IF strpos(src,'PERFORM assert_operation_log(p_i,p_s);')=0 THEN RAISE EXCEPTION 'report source drift'; END IF;
 EXECUTE replace(src,'PERFORM assert_operation_log(p_i,p_s);','PERFORM assert_operation_log(p_i,p_s); PERFORM assert_document_log(p_i,p_s);');
END $report$;
REVOKE ALL ON ALL TABLES IN SCHEMA fs09_private FROM PUBLIC,fs09_gateway;
REVOKE ALL ON FUNCTION doc_permitted(uuid,uuid,uuid,doc_kind,text),fs09_api.document_command(text,text,uuid,uuid,uuid,bigint,bigint,text,jsonb,text) FROM PUBLIC,fs09_gateway;
REVOKE EXECUTE ON FUNCTION fs09_api.apply_direct_pay(text,text,uuid,uuid,uuid,bigint,bigint,uuid,text) FROM fs09_gateway;
GRANT EXECUTE ON FUNCTION fs09_api.document_command(text,text,uuid,uuid,uuid,bigint,bigint,text,jsonb,text) TO fs09_gateway;
COMMIT;
