-- REVIEW ONLY / existing-document reference protocol, disposable local Supabase.
-- NO public issuer, no production evidence gate, no real-document collection.
-- Trusted fixture process verifies actual bytes via Storage API before issuing.
-- Postgres checks metadata/version/provenance bindings; it cannot attest bytes.
BEGIN;
DO $$ BEGIN
 IF current_database()<>'lmr_v2_disposable' OR to_regclass('registry_private.v2_disposable_fixture') IS NULL
 THEN RAISE EXCEPTION 'Disposable fixture required'; END IF;
 IF NOT EXISTS(SELECT 1 FROM registry_private.v2_disposable_fixture WHERE marker='synthetic-rc1-v2')
 OR to_regclass('registry_private.v2_review_evidence') IS NULL
 OR to_regclass('storage.buckets') IS NULL
 THEN RAISE EXCEPTION 'Hardened local Storage fixture required'; END IF;
END $$;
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
 bucket_id text NOT NULL CHECK(bucket_id ~ '^lmr-v2-evidence-qa-[a-f0-9-]{36}$'),
 object_path text NOT NULL CHECK(object_path ~ '^synthetic/[a-f0-9-]{36}\.bin$'),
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
-- Operator-only receipt issuer for disposable trusted verifier. Caller supplies
-- the byte digest from two consistent metadata reads around an actual download.
-- The independent custodian, not the issuer, attests documentary relevance.
CREATE FUNCTION registry_private.v2_issue_fixture_document_receipt(
 p_case_id uuid,p_version integer,p_upstream_reference uuid,p_source_kind text,p_bucket text,p_path text,
 p_metadata jsonb,p_sha256 text,p_size bigint,p_previously_submitted_at timestamptz) RETURNS uuid
LANGUAGE plpgsql VOLATILE SET search_path='' AS $$
DECLARE c registry_private.identity_review_cases%ROWTYPE; m jsonb; rid uuid; t timestamptz:=clock_timestamp();
BEGIN
 IF p_bucket IS NULL OR p_bucket !~ '^lmr-v2-evidence-qa-[a-f0-9-]{36}$' OR p_path IS NULL OR p_path !~ '^synthetic/[a-f0-9-]{36}\.bin$'
 OR p_upstream_reference IS NULL OR p_sha256 IS NULL OR p_sha256 !~ '^[0-9a-f]{64}$' OR p_size IS NULL OR p_size NOT BETWEEN 1 AND 5242880
 OR p_source_kind IS NULL OR p_source_kind NOT IN ('recommendation_letter','registration_document')
 OR p_previously_submitted_at IS NULL THEN RAISE EXCEPTION 'Invalid fixture receipt input' USING ERRCODE='22023'; END IF;
 PERFORM registry_private.v2_lock();
 SELECT * INTO c FROM registry_private.identity_review_cases WHERE id=p_case_id FOR UPDATE;
 IF NOT FOUND OR c.status<>'pending' OR c.operation<>'create' OR c.source='legacy' OR c.version IS DISTINCT FROM p_version
 OR p_previously_submitted_at>c.submitted_at THEN RAISE EXCEPTION 'Receipt requires current incoming case and pre-existing authorized source' USING ERRCODE='22023'; END IF;
 m:=registry_private.v2_document_metadata(p_bucket,p_path);
 IF m IS NULL OR m IS DISTINCT FROM p_metadata OR nullif(m->>'version','') IS NULL
 OR (m->>'created_at')::timestamptz>p_previously_submitted_at
 OR (m->>'updated_at')::timestamptz>c.submitted_at
 THEN RAISE EXCEPTION 'Missing, changed or newly collected source' USING ERRCODE='22023'; END IF;
 INSERT INTO registry_private.v2_existing_document_receipts(case_id,case_version,payload_digest,candidate_digest,
 upstream_reference,source_kind,bucket_id,object_path,object_id,object_version,metadata_digest,byte_sha256,byte_size,previously_submitted_at,issued_at,expires_at)
 VALUES(c.id,c.version,c.payload_digest,registry_private.v2_digest(c.candidate_snapshot),p_upstream_reference,p_source_kind,
 p_bucket,p_path,(m->>'id')::uuid,m->>'version',registry_private.v2_digest(m),p_sha256,p_size,p_previously_submitted_at,t,t+interval '15 minutes')
 RETURNING id INTO rid;
 RETURN rid;
END $$;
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
 registry_private.v2_issue_fixture_document_receipt(uuid,integer,uuid,text,text,text,jsonb,text,bigint,timestamptz),
 registry_private.v2_document_receipt_current(registry_private.v2_existing_document_receipts,registry_private.identity_review_cases)
 FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.registry_attest_existing_document_v2(uuid,uuid,text),
 public.registry_get_incoming_evidence_references_v2(uuid,integer) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.registry_attest_existing_document_v2(uuid,uuid,text),
 public.registry_get_incoming_evidence_references_v2(uuid,integer) TO authenticated;
COMMIT;
