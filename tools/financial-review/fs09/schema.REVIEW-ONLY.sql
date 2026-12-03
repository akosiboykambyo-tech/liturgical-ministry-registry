\set ON_ERROR_STOP on
-- REVIEW ONLY. Requires a disposable cluster, not a production migration.
DO $$ BEGIN IF current_database()<>'lmr_fs09_disposable' OR inet_server_addr() IS NOT NULL OR current_setting('port')<>'55439' THEN RAISE EXCEPTION 'disposable Unix-socket cluster required'; END IF; END $$;
BEGIN;
CREATE ROLE fs09_owner NOLOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE fs09_gateway NOLOGIN NOSUPERUSER NOBYPASSRLS;
CREATE ROLE fs09_fixture LOGIN IN ROLE fs09_gateway;
CREATE ROLE fs09_outsider LOGIN;
CREATE SCHEMA fs09_private AUTHORIZATION fs09_owner;
CREATE SCHEMA fs09_api AUTHORIZATION fs09_owner;
CREATE SCHEMA fs09_crypto AUTHORIZATION fs09_owner;
REVOKE ALL ON SCHEMA fs09_private,fs09_api,fs09_crypto FROM PUBLIC;
CREATE EXTENSION pgcrypto WITH SCHEMA fs09_crypto;
SET LOCAL ROLE fs09_owner;
SET LOCAL search_path=fs09_private,pg_catalog,pg_temp;
ALTER DEFAULT PRIVILEGES REVOKE EXECUTE ON FUNCTIONS FROM PUBLIC;
CREATE TYPE capability AS ENUM ('stage','verify','record','review','cancel','correct','custody','close','report','revoke');
CREATE TYPE doc_kind AS ENUM ('ack','validate','resolve','authorize','release','direct_pay','liquidate','return_ack','close_request');
CREATE TYPE decision_kind AS ENUM ('accepted','rejected','cancelled');
CREATE TABLE institution(id uuid PRIMARY KEY,revision bigint NOT NULL DEFAULT 0 CHECK(revision>=0),closed_through date);
CREATE TABLE scope(i uuid REFERENCES institution,s uuid,held boolean NOT NULL DEFAULT false,PRIMARY KEY(i,s));
CREATE TABLE principal(id uuid PRIMARY KEY,active boolean NOT NULL DEFAULT true);
CREATE TABLE fixture_key(id boolean PRIMARY KEY DEFAULT true CHECK(id),secret bytea NOT NULL CHECK(octet_length(secret)>=32));
CREATE TABLE session(i uuid REFERENCES institution,id uuid,actor uuid REFERENCES principal,expires timestamptz NOT NULL,revoked boolean NOT NULL DEFAULT false,PRIMARY KEY(i,id),UNIQUE(i,id,actor));
CREATE TABLE grant_row(i uuid,s uuid,actor uuid REFERENCES principal,cap capability,expires timestamptz NOT NULL,revoked boolean NOT NULL DEFAULT false,PRIMARY KEY(i,s,actor,cap),FOREIGN KEY(i,s) REFERENCES scope);
CREATE TABLE appointment(i uuid,s uuid,issuer uuid REFERENCES principal,kind doc_kind,valid_from date NOT NULL,valid_until date NOT NULL CHECK(valid_until>=valid_from),revoked boolean NOT NULL DEFAULT false,PRIMARY KEY(i,s,issuer,kind),FOREIGN KEY(i,s) REFERENCES scope);
CREATE TABLE command_log(i uuid REFERENCES institution,revision bigint CHECK(revision>0),s uuid NOT NULL,actor uuid REFERENCES principal,session_id uuid NOT NULL,request_id uuid NOT NULL,action text NOT NULL,payload jsonb NOT NULL,executed_at timestamptz NOT NULL,result jsonb NOT NULL,PRIMARY KEY(i,revision),UNIQUE(i,actor,request_id),FOREIGN KEY(i,s) REFERENCES scope,FOREIGN KEY(i,session_id,actor) REFERENCES session(i,id,actor));
CREATE TABLE evidence(i uuid,s uuid,id uuid,owner_id uuid REFERENCES principal,kind doc_kind NOT NULL,target uuid NOT NULL,amount bigint NOT NULL CHECK(amount>=0),issuer uuid REFERENCES principal,issued date NOT NULL,ref text NOT NULL CHECK(length(ref) BETWEEN 1 AND 200 AND ref=btrim(ref)),content bytea NOT NULL CHECK(octet_length(content) BETWEEN 1 AND 1048576),digest bytea GENERATED ALWAYS AS(sha256(content)) STORED,PRIMARY KEY(i,s,id),UNIQUE(i,ref),UNIQUE(i,digest),FOREIGN KEY(i,s) REFERENCES scope);
CREATE TABLE verification(i uuid,s uuid,id uuid,verifier uuid REFERENCES principal,digest bytea NOT NULL,binding_digest bytea NOT NULL CHECK(octet_length(binding_digest)=32),revision bigint NOT NULL,PRIMARY KEY(i,s,id),FOREIGN KEY(i,s,id) REFERENCES evidence,FOREIGN KEY(i,revision) REFERENCES command_log DEFERRABLE INITIALLY DEFERRED);
CREATE TABLE document(i uuid,s uuid,id uuid,evidence_id uuid NOT NULL,recorder uuid REFERENCES principal,kind doc_kind NOT NULL,target uuid NOT NULL,amount bigint NOT NULL CHECK(amount>=0),issuer uuid NOT NULL,issued date NOT NULL,replaces uuid,record_revision bigint NOT NULL,PRIMARY KEY(i,s,id),UNIQUE(i,s,evidence_id),UNIQUE(i,s,replaces),FOREIGN KEY(i,s,evidence_id) REFERENCES evidence,FOREIGN KEY(i,s,replaces) REFERENCES document,FOREIGN KEY(i,s,issuer,kind) REFERENCES appointment,FOREIGN KEY(i,record_revision) REFERENCES command_log DEFERRABLE INITIALLY DEFERRED);
CREATE TABLE disposition(i uuid,s uuid,doc uuid,status decision_kind NOT NULL,actor uuid REFERENCES principal,reason text NOT NULL CHECK(length(btrim(reason)) BETWEEN 1 AND 1000),revision bigint NOT NULL,PRIMARY KEY(i,s,doc),FOREIGN KEY(i,s,doc) REFERENCES document,FOREIGN KEY(i,revision) REFERENCES command_log DEFERRABLE INITIALLY DEFERRED);
CREATE TABLE correction(i uuid,s uuid,id uuid,doc uuid NOT NULL,requester uuid REFERENCES principal,reason text NOT NULL CHECK(length(btrim(reason)) BETWEEN 1 AND 1000),revision bigint NOT NULL,PRIMARY KEY(i,s,id),FOREIGN KEY(i,s,doc) REFERENCES document,FOREIGN KEY(i,revision) REFERENCES command_log DEFERRABLE INITIALLY DEFERRED);
CREATE UNIQUE INDEX one_correction_docket ON correction(i,s,doc);
CREATE TABLE correction_review(i uuid,s uuid,id uuid,reviewer uuid REFERENCES principal,approved boolean NOT NULL,reason text NOT NULL CHECK(length(btrim(reason)) BETWEEN 1 AND 1000),revision bigint NOT NULL,PRIMARY KEY(i,s,id),FOREIGN KEY(i,s,id) REFERENCES correction,FOREIGN KEY(i,revision) REFERENCES command_log DEFERRABLE INITIALLY DEFERRED);
CREATE TABLE period_seal(i uuid REFERENCES institution,through_date date,revision bigint NOT NULL,actor uuid REFERENCES principal,PRIMARY KEY(i,through_date),FOREIGN KEY(i,revision) REFERENCES command_log DEFERRABLE INITIALLY DEFERRED);
CREATE FUNCTION deny_mutation() RETURNS trigger LANGUAGE plpgsql SET search_path=pg_catalog AS $$BEGIN RAISE EXCEPTION 'append-only history'; END$$;
DO $$DECLARE t text; BEGIN FOREACH t IN ARRAY ARRAY['command_log','evidence','verification','document','disposition','correction','correction_review','period_seal'] LOOP EXECUTE format('CREATE TRIGGER immutable_history BEFORE UPDATE OR DELETE ON fs09_private.%I FOR EACH ROW EXECUTE FUNCTION fs09_private.deny_mutation()',t); END LOOP; END$$;
-- Owner-only policy, even with FORCE RLS. Gateway has no private table privileges and no policy.
DO $$DECLARE t text; BEGIN FOR t IN SELECT tablename FROM pg_tables WHERE schemaname='fs09_private' LOOP EXECUTE format('ALTER TABLE fs09_private.%I ENABLE ROW LEVEL SECURITY',t); EXECUTE format('ALTER TABLE fs09_private.%I FORCE ROW LEVEL SECURITY',t); EXECUTE format('CREATE POLICY owner_only ON fs09_private.%I TO fs09_owner USING (true) WITH CHECK (true)',t); END LOOP; END$$;
CREATE FUNCTION must(ok boolean,msg text) RETURNS void LANGUAGE plpgsql SET search_path=pg_catalog AS $$BEGIN IF ok IS DISTINCT FROM true THEN RAISE EXCEPTION '%',msg; END IF; END$$;
CREATE FUNCTION manila_day(t timestamptz) RETURNS date LANGUAGE sql IMMUTABLE SET search_path=pg_catalog AS $$SELECT (t AT TIME ZONE 'Asia/Manila')::date$$;
-- Fixed-time equality for 32-byte fixture assertion MACs. Not a production JWT verifier.
CREATE FUNCTION eq_mac(a bytea,b bytea) RETURNS boolean LANGUAGE plpgsql IMMUTABLE SET search_path=pg_catalog AS $$DECLARE x int:=0; BEGIN IF octet_length(a) IS DISTINCT FROM 32 OR octet_length(b) IS DISTINCT FROM 32 THEN RETURN false; END IF; FOR j IN 0..31 LOOP x:=x | (get_byte(a,j) # get_byte(b,j)); END LOOP; RETURN x=0; END$$;
CREATE FUNCTION auth_assertion(p_token text,p_mac text,p_i uuid) RETURNS jsonb LANGUAGE plpgsql SET search_path=pg_catalog,fs09_private,pg_temp AS $$DECLARE c jsonb; raw json; secret_key bytea; n bigint:=floor(extract(epoch FROM clock_timestamp())); BEGIN
 PERFORM must(length(p_token) BETWEEN 1 AND 2048 AND p_mac ~ '^[0-9a-f]{64}$','invalid assertion');
 SELECT secret INTO STRICT secret_key FROM fixture_key WHERE id;
 PERFORM must(eq_mac(fs09_crypto.hmac(convert_to(p_token,'UTF8'),secret_key,'sha256'),decode(p_mac,'hex')),'invalid signature');
 raw:=p_token::json; PERFORM must(json_typeof(raw)='object' AND (SELECT count(*) FROM json_each(raw))=9,'invalid claims'); c:=raw::jsonb;
 PERFORM must(jsonb_typeof(c)='object' AND (SELECT count(*) FROM jsonb_object_keys(c))=9 AND c ?& ARRAY['iss','aud','sub','sid','institution','iat','exp','role','anonymous'],'invalid claims');
 PERFORM must(c->>'iss'='urn:lmr:fs09:fixture' AND c->>'aud'='lmr-finance-review' AND c->>'role'='authenticated' AND c->'anonymous'='false'::jsonb AND (c->>'institution')::uuid=p_i,'invalid audience or identity');
 PERFORM must(jsonb_typeof(c->'iat')='number' AND jsonb_typeof(c->'exp')='number' AND c->>'iat' ~ '^[0-9]{1,12}$' AND c->>'exp' ~ '^[0-9]{1,12}$' AND (c->>'iat')::bigint<=n AND (c->>'exp')::bigint>n AND (c->>'exp')::bigint-(c->>'iat')::bigint BETWEEN 1 AND 300,'expired or invalid assertion lifetime');
 PERFORM must(NOT EXISTS(SELECT 1 FROM unnest(ARRAY['iss','aud','sub','sid','institution','role']) f WHERE jsonb_typeof(c->f) IS DISTINCT FROM 'string') AND (c->>'sub')::uuid::text=c->>'sub' AND (c->>'sid')::uuid::text=c->>'sid' AND (c->>'institution')::uuid::text=c->>'institution','invalid subject'); RETURN c;
END$$;
CREATE FUNCTION fresh_actor(c jsonb,p_i uuid,p_s uuid,p_cap capability) RETURNS uuid LANGUAGE plpgsql SET search_path=pg_catalog,fs09_private,pg_temp AS $$DECLARE a uuid:=(c->>'sub')::uuid; BEGIN
 -- Caller holds institution lock first. All grant/session mutations must follow this same protocol.
 PERFORM must((c->>'exp')::bigint>extract(epoch FROM clock_timestamp()),'expired assertion');
 PERFORM 1 FROM session se JOIN principal pr ON pr.id=se.actor WHERE se.i=p_i AND se.id=(c->>'sid')::uuid AND se.actor=a AND NOT se.revoked AND pr.active AND se.expires>clock_timestamp() FOR SHARE OF se,pr; PERFORM must(FOUND,'inactive session');
 PERFORM 1 FROM grant_row g WHERE g.i=p_i AND g.s=p_s AND g.actor=a AND g.cap=p_cap AND NOT g.revoked AND g.expires>clock_timestamp() FOR SHARE; PERFORM must(FOUND,'scope or capability denied'); RETURN a;
END$$;
CREATE FUNCTION authority_ok(p_i uuid,p_s uuid,p_issuer uuid,p_kind doc_kind,p_issued date,p_day date) RETURNS boolean LANGUAGE plpgsql SET search_path=pg_catalog,fs09_private,pg_temp AS $$BEGIN
 PERFORM 1 FROM appointment ap JOIN principal pr ON pr.id=ap.issuer WHERE ap.i=p_i AND ap.s=p_s AND ap.issuer=p_issuer AND ap.kind=p_kind AND NOT ap.revoked AND pr.active AND p_issued BETWEEN ap.valid_from AND ap.valid_until AND p_day BETWEEN ap.valid_from AND ap.valid_until AND p_issued<=p_day FOR SHARE OF ap,pr; RETURN FOUND;
END$$;
-- Strict top-level types, no actor or clock supplied by the caller.
CREATE FUNCTION validate_shape(action text,p jsonb) RETURNS capability LANGUAGE plpgsql SET search_path=pg_catalog,fs09_private,pg_temp AS $$DECLARE keys text[]; cap capability; f text; BEGIN
 CASE action
 WHEN 'stage' THEN keys:=ARRAY['id','kind','target','amount','issuer','issued','ref','content_hex']; cap:='stage';
 WHEN 'verify' THEN keys:=ARRAY['id','digest','kind','target','amount','issuer','issued','ref']; cap:='verify';
 WHEN 'record' THEN keys:=ARRAY['id','evidence','kind','target','amount','issuer','issued','replaces']; cap:='record';
 WHEN 'decide' THEN keys:=ARRAY['id','status','reason']; cap:='review';
 WHEN 'cancel' THEN keys:=ARRAY['id','reason']; cap:='cancel';
 WHEN 'correct' THEN keys:=ARRAY['id','document','reason']; cap:='correct';
 WHEN 'review_correction' THEN keys:=ARRAY['id','approved','reason']; cap:='review';
 WHEN 'hold' THEN keys:=ARRAY['held']; cap:='custody';
 WHEN 'close' THEN keys:=ARRAY['through']; cap:='close';
 WHEN 'revoke_session' THEN keys:=ARRAY['session']; cap:='revoke';
 WHEN 'revoke_grant' THEN keys:=ARRAY['actor','capability']; cap:='revoke';
 ELSE RAISE EXCEPTION 'unknown action'; END CASE;
 PERFORM must(jsonb_typeof(p)='object' AND p ?& keys AND (SELECT count(*) FROM jsonb_object_keys(p))=cardinality(keys) AND length(p::text)<=2100000,'invalid command shape');
 FOREACH f IN ARRAY keys LOOP
 IF f='replaces' AND p->f='null'::jsonb THEN CONTINUE; END IF;
 IF f IN ('held','approved') THEN PERFORM must(jsonb_typeof(p->f)='boolean','boolean required');
 ELSE PERFORM must(jsonb_typeof(p->f)='string' AND length(p->>f)>0 AND p->>f=btrim(p->>f),'string required'); END IF;
 IF f='amount' THEN PERFORM must(p->>f ~ '^(0|[1-9][0-9]{0,18})$','canonical amount required'); PERFORM (p->>f)::bigint; END IF;
 IF f IN ('id','target','issuer','evidence','replaces','document','session','actor') THEN PERFORM (p->>f)::uuid; END IF;
 IF f IN ('issued','through') THEN PERFORM must(p->>f ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$','ISO date required'); PERFORM (p->>f)::date; END IF;
 END LOOP; RETURN cap;
END$$;
CREATE FUNCTION evidence_binding(e evidence) RETURNS bytea LANGUAGE sql STABLE SET search_path=pg_catalog,fs09_private,pg_temp AS $$SELECT sha256(convert_to(jsonb_build_object('institution',e.i,'scope',e.s,'id',e.id,'owner',e.owner_id,'kind',e.kind,'target',e.target,'amount',e.amount::text,'issuer',e.issuer,'issued',e.issued,'ref',e.ref,'digest',encode(e.digest,'hex'))::text,'UTF8'))$$;
CREATE FUNCTION fs09_api.execute(p_token text,p_mac text,p_i uuid,p_s uuid,p_request uuid,p_expected bigint,p_action text,p jsonb) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fs09_private,pg_temp AS $$
DECLARE c jsonb; a uuid; needed capability; rev bigint; closed date; old command_log%ROWTYPE; ev evidence%ROWTYPE; v verification%ROWTYPE; d document%ROWTYPE; previous document%ROWTYPE; cr correction%ROWTYPE; v_id uuid; day date; now_at timestamptz; result jsonb; logged_payload jsonb; k doc_kind; amount_cents bigint; target_id uuid; issuer_id uuid; issued_day date; status decision_kind; prior uuid; held_now boolean;
BEGIN
 PERFORM must(p_request IS NOT NULL AND p_expected>=0 AND p_s IS NOT NULL,'invalid envelope');
 c:=auth_assertion(p_token,p_mac,p_i); needed:=validate_shape(p_action,p);
 logged_payload:=CASE WHEN p_action='stage' THEN (p-'content_hex')||jsonb_build_object('content_sha256',encode(sha256(decode(p->>'content_hex','hex')),'hex')) ELSE p END;
 -- Precheck without row locks, avoids holding grant locks while waiting for institution lock.
 PERFORM must(EXISTS(SELECT 1 FROM grant_row g WHERE g.i=p_i AND g.s=p_s AND g.actor=(c->>'sub')::uuid AND g.cap=needed AND NOT g.revoked AND g.expires>clock_timestamp()),'scope or capability denied');
 SELECT revision,closed_through INTO STRICT rev,closed FROM institution WHERE institution.id=p_i FOR UPDATE;
 a:=fresh_actor(c,p_i,p_s,needed); now_at:=clock_timestamp(); day:=manila_day(now_at);
 SELECT * INTO old FROM command_log l WHERE l.i=p_i AND l.actor=a AND l.request_id=p_request;
 IF FOUND THEN PERFORM must(old.s=p_s AND old.action=p_action AND old.payload=logged_payload,'replay conflict'); RETURN old.result; END IF;
 PERFORM must(rev=p_expected,'stale revision'); rev:=rev+1; v_id:=(p->>'id')::uuid;
 SELECT sc.held INTO STRICT held_now FROM scope sc WHERE sc.i=p_i AND sc.s=p_s;
 IF p_action IN ('stage','record') THEN k:=(p->>'kind')::doc_kind; amount_cents:=(p->>'amount')::bigint; target_id:=(p->>'target')::uuid; issuer_id:=(p->>'issuer')::uuid; issued_day:=(p->>'issued')::date; PERFORM must(amount_cents>0 OR k='close_request','positive amount required'); END IF;
 CASE p_action
 WHEN 'stage' THEN
  PERFORM must(p->>'content_hex' ~ '^[0-9a-f]+$' AND length(p->>'content_hex')%2=0,'invalid bytes');
  PERFORM must(issued_day<=day,'future issue date'); INSERT INTO evidence(i,s,id,owner_id,kind,target,amount,issuer,issued,ref,content) VALUES(p_i,p_s,v_id,a,k,target_id,amount_cents,issuer_id,issued_day,p->>'ref',decode(p->>'content_hex','hex'));
 WHEN 'verify' THEN
  SELECT * INTO STRICT ev FROM evidence e WHERE (e.i,e.s,e.id)=(p_i,p_s,v_id);
  PERFORM must(ev.owner_id<>a AND ev.issuer<>a AND encode(ev.digest,'hex')=p->>'digest' AND (ev.kind,ev.target,ev.amount,ev.issuer,ev.issued,ev.ref)=((p->>'kind')::doc_kind,(p->>'target')::uuid,(p->>'amount')::bigint,(p->>'issuer')::uuid,(p->>'issued')::date,p->>'ref'),'independent exact evidence verification required'); INSERT INTO verification VALUES(p_i,p_s,v_id,a,ev.digest,evidence_binding(ev),rev);
 WHEN 'record' THEN
  SELECT * INTO STRICT ev FROM evidence e WHERE (e.i,e.s,e.id)=(p_i,p_s,(p->>'evidence')::uuid); SELECT * INTO STRICT v FROM verification e WHERE (e.i,e.s,e.id)=(ev.i,ev.s,ev.id);
  PERFORM must(ev.owner_id=a AND v.verifier<>a AND v.verifier<>ev.issuer AND v.digest=ev.digest AND v.binding_digest=evidence_binding(ev) AND (ev.kind,ev.target,ev.amount,ev.issuer,ev.issued)=(k,target_id,amount_cents,issuer_id,issued_day),'evidence binding mismatch');
  PERFORM must(a<>issuer_id AND authority_ok(p_i,p_s,issuer_id,k,issued_day,day),'issuer authority denied'); prior:=(p->>'replaces')::uuid;
  IF prior IS NOT NULL THEN SELECT * INTO STRICT previous FROM document dd WHERE (dd.i,dd.s,dd.id)=(p_i,p_s,prior); PERFORM must((previous.kind,previous.target)=(k,target_id) AND EXISTS(SELECT 1 FROM disposition x WHERE (x.i,x.s,x.doc)=(p_i,p_s,prior) AND x.status IN ('rejected','cancelled')),'replacement requires rejected or cancelled same target'); END IF;
  INSERT INTO document VALUES(p_i,p_s,v_id,ev.id,a,k,target_id,amount_cents,issuer_id,issued_day,prior,rev);
 WHEN 'decide','cancel' THEN
  SELECT * INTO STRICT d FROM document dd WHERE (dd.i,dd.s,dd.id)=(p_i,p_s,v_id); SELECT * INTO STRICT v FROM verification vv WHERE (vv.i,vv.s,vv.id)=(p_i,p_s,d.evidence_id);
  IF p_action='cancel' THEN PERFORM must(d.recorder=a,'only recorder may cancel pending document'); status:='cancelled';
  ELSE status:=(p->>'status')::decision_kind; PERFORM must(status IN ('accepted','rejected') AND a<>d.recorder AND a<>d.issuer AND a<>v.verifier,'independent document decision required');
   IF status='accepted' THEN PERFORM must(authority_ok(p_i,p_s,d.issuer,d.kind,d.issued,day),'issuer authority denied'); PERFORM must(NOT held_now OR d.kind NOT IN ('validate','ack'),'custody hold'); END IF;
  END IF; INSERT INTO disposition VALUES(p_i,p_s,v_id,status,a,p->>'reason',rev);
 WHEN 'correct' THEN
  SELECT * INTO STRICT d FROM document dd WHERE (dd.i,dd.s,dd.id)=(p_i,p_s,(p->>'document')::uuid); PERFORM must(EXISTS(SELECT 1 FROM disposition x WHERE (x.i,x.s,x.doc)=(p_i,p_s,d.id) AND x.status='accepted'),'only accepted documents require correction docket'); INSERT INTO correction VALUES(p_i,p_s,v_id,d.id,a,p->>'reason',rev);
 WHEN 'review_correction' THEN
  SELECT * INTO STRICT cr FROM correction cc WHERE (cc.i,cc.s,cc.id)=(p_i,p_s,v_id); SELECT * INTO STRICT d FROM document dd WHERE (dd.i,dd.s,dd.id)=(p_i,p_s,cr.doc);
  PERFORM must(a<>cr.requester AND a<>d.recorder AND a<>d.issuer AND NOT EXISTS(SELECT 1 FROM disposition x WHERE (x.i,x.s,x.doc)=(p_i,p_s,d.id) AND x.actor=a),'independent correction review required'); INSERT INTO correction_review VALUES(p_i,p_s,v_id,a,(p->>'approved')::boolean,p->>'reason',rev);
 WHEN 'hold' THEN UPDATE scope sc SET held=(p->>'held')::boolean WHERE (sc.i,sc.s)=(p_i,p_s);
 WHEN 'close' THEN
  PERFORM must((p->>'through')::date<day AND (closed IS NULL OR (p->>'through')::date>closed),'invalid close date');
  PERFORM must(NOT EXISTS(SELECT 1 FROM scope sc WHERE sc.i=p_i AND NOT EXISTS(SELECT 1 FROM grant_row g WHERE (g.i,g.s,g.actor,g.cap)=(sc.i,sc.s,a,'close'::capability) AND NOT g.revoked AND g.expires>clock_timestamp())),'all-scope close authority required');
  PERFORM must(NOT EXISTS(SELECT 1 FROM document dd WHERE dd.i=p_i AND NOT EXISTS(SELECT 1 FROM disposition x WHERE (x.i,x.s,x.doc)=(dd.i,dd.s,dd.id))) AND NOT EXISTS(SELECT 1 FROM correction cc WHERE cc.i=p_i AND NOT EXISTS(SELECT 1 FROM correction_review x WHERE (x.i,x.s,x.id)=(cc.i,cc.s,cc.id))),'unresolved documentary work');
  INSERT INTO period_seal VALUES(p_i,(p->>'through')::date,rev,a); UPDATE institution n SET closed_through=(p->>'through')::date WHERE n.id=p_i;
 WHEN 'revoke_session' THEN UPDATE session se SET revoked=true WHERE se.i=p_i AND se.id=(p->>'session')::uuid AND se.actor<>a AND NOT se.revoked AND EXISTS(SELECT 1 FROM grant_row g WHERE g.i=p_i AND g.s=p_s AND g.actor=se.actor) AND NOT EXISTS(SELECT 1 FROM grant_row g WHERE g.i=p_i AND g.actor=se.actor AND g.s<>p_s AND NOT EXISTS(SELECT 1 FROM grant_row cg WHERE cg.i=p_i AND cg.s=g.s AND cg.actor=a AND cg.cap='revoke' AND NOT cg.revoked AND cg.expires>clock_timestamp())); PERFORM must(FOUND,'session revocation denied');
 WHEN 'revoke_grant' THEN UPDATE grant_row g SET revoked=true WHERE (g.i,g.s,g.actor,g.cap)=(p_i,p_s,(p->>'actor')::uuid,(p->>'capability')::capability) AND g.actor<>a AND NOT g.revoked; PERFORM must(FOUND,'grant revocation denied');
 END CASE;
 result:=jsonb_build_object('revision',rev,'posting_day',day,'review_only',true,'financial_write',false); INSERT INTO command_log VALUES(p_i,rev,p_s,a,(c->>'sid')::uuid,p_request,p_action,logged_payload,now_at,result); UPDATE institution n SET revision=rev WHERE n.id=p_i; RETURN result;
END$$;
CREATE FUNCTION fs09_api.report(p_token text,p_mac text,p_i uuid,p_s uuid) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog,fs09_private,pg_temp AS $$DECLARE c jsonb; a uuid; rev bigint; BEGIN
 c:=auth_assertion(p_token,p_mac,p_i); PERFORM must(EXISTS(SELECT 1 FROM grant_row g WHERE g.i=p_i AND g.s=p_s AND g.actor=(c->>'sub')::uuid AND g.cap='report' AND NOT g.revoked AND g.expires>clock_timestamp()),'scope or capability denied'); SELECT revision INTO STRICT rev FROM institution WHERE id=p_i FOR SHARE; a:=fresh_actor(c,p_i,p_s,'report');
 RETURN jsonb_build_object('revision',rev,'documents',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',d.id,'kind',d.kind,'target',d.target,'amount',d.amount::text,'status',coalesce(x.status::text,'pending')) ORDER BY d.id),'[]'::jsonb) FROM document d LEFT JOIN disposition x ON (x.i,x.s,x.doc)=(d.i,d.s,d.id) WHERE d.i=p_i AND d.s=p_s),'curia_balance',NULL,'review_only',true);
END$$;
REVOKE ALL ON ALL TABLES IN SCHEMA fs09_private FROM PUBLIC,fs09_gateway;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA fs09_private,fs09_api FROM PUBLIC,fs09_gateway;
GRANT USAGE ON SCHEMA fs09_api TO fs09_gateway;
GRANT EXECUTE ON FUNCTION fs09_api.execute(text,text,uuid,uuid,uuid,bigint,text,jsonb),fs09_api.report(text,text,uuid,uuid) TO fs09_gateway;
COMMIT;
