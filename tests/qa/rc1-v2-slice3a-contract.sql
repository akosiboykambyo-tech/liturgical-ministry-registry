-- Disposable-only post-hardening contract, no production records.
\set ON_ERROR_STOP on
DO $test$
DECLARE
 a uuid; b uuid; c uuid; ordinary uuid;
 m1 uuid; m2 uuid; ass1 uuid; ass2 uuid; k uuid; ca uuid; oldca uuid; legacy uuid; x jsonb; y jsonb; opts jsonb; ev jsonb; oldev jsonb; snapshot jsonb; oldrev bigint; v integer; r jsonb;
 names text[]:=ARRAY['members','member_ministries','duplicate_flags','import_batches','audit_logs'];
 t text; role_name text; op text; n integer; prior_audit bigint;
 payload jsonb:=jsonb_build_object('first_name','HardeningA','last_name','EvidenceTest','parish','QA parish','ministries',jsonb_build_array('Mother Butler Guild'),'service_year',2026);
 reason text:='Existing verified ministry record inspected by independent synthetic reviewer.';
BEGIN
 -- Synthetic users created by Slice 1/2 tests are not reused: distinct grants.
 SELECT user_id INTO a FROM registry_private.registration_administrators WHERE active ORDER BY user_id LIMIT 1;
 SELECT user_id INTO b FROM registry_private.identity_reviewer_grants WHERE active AND revoked_at IS NULL AND user_id<>a ORDER BY user_id LIMIT 1;
 IF b IS NULL THEN RAISE EXCEPTION 'Independent reviewer fixture unavailable'; END IF;
 SELECT user_id INTO c FROM registry_private.registration_administrators WHERE active AND user_id NOT IN(a,b) ORDER BY user_id LIMIT 1;
 IF c IS NULL THEN c:=gen_random_uuid(); INSERT INTO auth.users(id) VALUES(c); INSERT INTO registry_private.registration_administrators(user_id,active) VALUES(c,true); END IF;
 UPDATE registry_private.identity_reviewer_grants SET active=false,revoked_at=now(),revoked_by=a WHERE user_id=c AND active;
 SELECT id INTO ordinary FROM auth.users WHERE id NOT IN(SELECT user_id FROM registry_private.registration_administrators) LIMIT 1;
 IF ordinary IS NULL THEN ordinary:=gen_random_uuid(); INSERT INTO auth.users(id) VALUES(ordinary); END IF;
 -- Fixture effective ACL assertion, including formerly granted column rights.
 FOREACH t IN ARRAY names LOOP
  FOREACH role_name IN ARRAY ARRAY['anon','authenticated','service_role'] LOOP
   IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname=role_name) THEN CONTINUE; END IF;
   FOREACH op IN ARRAY ARRAY['INSERT','UPDATE','DELETE','TRUNCATE','TRIGGER','REFERENCES'] LOOP
    IF has_table_privilege(role_name,format('public.%I',t),op) THEN RAISE EXCEPTION 'Unexpected % privilege on % for %',op,t,role_name; END IF;
   END LOOP;
   IF has_any_column_privilege(role_name,format('public.%I',t),'INSERT') OR has_any_column_privilege(role_name,format('public.%I',t),'UPDATE') THEN RAISE EXCEPTION 'Unexpected column write grant'; END IF;
  END LOOP;
 END LOOP;
 RAISE NOTICE 'PASS S3A H01: protected fixture tables have no direct write/DDL privileges for tested API roles';
 PERFORM set_config('request.jwt.claim.sub',a::text,true);
 x:=public.registry_submit_registration_v2(gen_random_uuid(),payload);
 m1:=(x->>'member_id')::uuid;
 IF x->>'status'<>'created' OR m1 IS NULL THEN RAISE EXCEPTION 'Unexpected creation result: %',x; END IF;
 y:=public.registry_submit_registration_v2(gen_random_uuid(),payload||jsonb_build_object('first_name','CollisionTarget','last_name','SeparateName'));
 m2:=(y->>'member_id')::uuid;
 IF y->>'status'<>'created' OR m2 IS NULL THEN RAISE EXCEPTION 'Expected second synthetic member'; END IF;
 SELECT id INTO ass1 FROM public.member_ministries WHERE member_id=m1 LIMIT 1;
 SELECT id INTO ass2 FROM public.member_ministries WHERE member_id=m2 LIMIT 1;
 -- Fixture-only evidence metadata; no document bytes or new personal identifiers.
 UPDATE public.member_ministries SET status='New',document_url='qa-only/evidence-1.pdf',start_date=DATE '2026-01-01',expiration_date=DATE '2027-01-01' WHERE id=ass1;
 UPDATE public.member_ministries SET status='New',document_url='qa-only/evidence-2.pdf',start_date=DATE '2026-01-01',expiration_date=DATE '2027-01-01' WHERE id=ass2;
 -- Independent protection even at definer/fixture owner privilege level.
 BEGIN DELETE FROM public.members WHERE id=m1; RAISE EXCEPTION 'delete guard failed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN UPDATE public.audit_logs SET admin_action='qa-tamper' WHERE id=(SELECT id FROM public.audit_logs LIMIT 1); RAISE EXCEPTION 'audit guard failed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN TRUNCATE public.audit_logs; RAISE EXCEPTION 'truncate guard failed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RAISE NOTICE 'PASS S3A H01: protected deletion and audit modification/truncation rejected';
 x:=public.registry_submit_registration_v2(gen_random_uuid(),payload||jsonb_build_object('ministries',jsonb_build_array('Ministry of Liturgical Music')));
 ca:=(x->>'case_id')::uuid; v:=(x->>'version')::integer;
 IF x->>'status'<>'review_required' OR ca IS NULL THEN RAISE EXCEPTION 'Expected review case %',x; END IF;
 -- Nonreviewer unrelated administrator sees neither details nor enumeration.
 PERFORM set_config('request.jwt.claim.sub',c::text,true);
 IF public.registry_get_identity_review_v2(ca)->>'status'<>'not_found' THEN RAISE EXCEPTION 'Unrelated admin accessed review case'; END IF;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(public.registry_list_identity_reviews_v2(100,NULL)) i WHERE i->>'case_id'=ca::text) THEN RAISE EXCEPTION 'Unrelated case enumerated'; END IF;
 BEGIN PERFORM public.registry_get_review_evidence_options_v2(ca,v); RAISE EXCEPTION 'Nonreviewer evidence read'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 PERFORM set_config('request.jwt.claim.sub',a::text,true);
 x:=public.registry_get_identity_review_v2(ca);
 IF x ? 'candidates' OR x ? 'related_case_ids' OR x->>'case_id'<>ca::text THEN RAISE EXCEPTION 'Submitter disclosure violation'; END IF;
 BEGIN PERFORM public.registry_get_review_evidence_options_v2(ca,v); RAISE EXCEPTION 'Self evidence review allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RAISE NOTICE 'PASS S3A M03: unrelated admin denied, submitter minimization, independent evidence read';
 PERFORM set_config('request.jwt.claim.sub',b::text,true);
 SELECT count(*) INTO prior_audit FROM public.audit_logs;
 BEGIN PERFORM public.registry_resolve_identity_review_v2(gen_random_uuid(),ca,v,'same_person',m1,reason); RAISE EXCEPTION 'Old terminal endpoint bypass'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.registry_resolve_identity_review_with_evidence_v2(gen_random_uuid(),ca,v,'same_person',m1,reason,NULL); RAISE EXCEPTION 'No evidence accepted'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 opts:=public.registry_get_review_evidence_options_v2(ca,v)->'options';
 SELECT jsonb_build_array(i-'source'||jsonb_build_object('disposition','same_person')) INTO ev FROM jsonb_array_elements(opts) i WHERE i->>'assignment_id'=ass1::text;
 IF ev IS NULL THEN RAISE EXCEPTION 'Expected verified evidence option: %',opts; END IF;
 oldev:=ev;
 BEGIN PERFORM public.registry_resolve_identity_review_with_evidence_v2(gen_random_uuid(),ca,v,'same_person',m1,reason,jsonb_build_array(ev->0||jsonb_build_object('assignment_id',ass2))); RAISE EXCEPTION 'Unrelated evidence accepted'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 UPDATE public.member_ministries SET document_url='qa-only/evidence-1-revised.pdf' WHERE id=ass1;
 BEGIN PERFORM public.registry_resolve_identity_review_with_evidence_v2(gen_random_uuid(),ca,v,'same_person',m1,reason,oldev); RAISE EXCEPTION 'Changed evidence accepted'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 IF EXISTS(SELECT 1 FROM registry_private.v2_review_evidence WHERE case_id=ca) THEN RAISE EXCEPTION 'Rejected decision created evidence'; END IF;
 opts:=public.registry_get_review_evidence_options_v2(ca,v)->'options';
 SELECT jsonb_build_array(i-'source'||jsonb_build_object('disposition','same_person')) INTO ev FROM jsonb_array_elements(opts) i WHERE i->>'assignment_id'=ass1::text;
 k:=gen_random_uuid();
 x:=public.registry_resolve_identity_review_with_evidence_v2(k,ca,v,'same_person',m1,reason,ev);
 IF x->>'status'<>'resolved' OR x->>'member_id'<>m1::text THEN RAISE EXCEPTION 'Evidence-based same person failed: %',x; END IF;
 y:=public.registry_resolve_identity_review_with_evidence_v2(k,ca,v,'same_person',m1,reason,ev);
 IF x<>y OR (SELECT count(*) FROM registry_private.v2_review_evidence WHERE case_id=ca)<>1 THEN RAISE EXCEPTION 'Evidence replay not idempotent'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.member_ministries WHERE id=ass1 AND status='New' AND document_url='qa-only/evidence-1-revised.pdf') THEN RAISE EXCEPTION 'Existing evidence lost'; END IF;
 RAISE NOTICE 'PASS S3A H02: missing/unrelated/changed evidence rejected; verified reference resolution and exact replay';
 -- Distinct incoming identity must hold until trustworthy incoming reference exists.
 PERFORM set_config('request.jwt.claim.sub',a::text,true);
 x:=public.registry_submit_registration_v2(gen_random_uuid(),payload);
 ca:=(x->>'case_id')::uuid; v:=(x->>'version')::integer;
 PERFORM set_config('request.jwt.claim.sub',b::text,true);
 BEGIN PERFORM public.registry_resolve_identity_review_with_evidence_v2(gen_random_uuid(),ca,v,'different_person',NULL,reason,ev); RAISE EXCEPTION 'Unproven distinct-person approved'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RAISE NOTICE 'PASS S3A H02: unproven distinct incoming identity fails closed';
 -- Collision-aware correction: only subject evidence is insufficient.
 PERFORM set_config('request.jwt.claim.sub',a::text,true);
 snapshot:=public.registry_get_identity_subject_v2(m1); oldrev:=(snapshot->>'identity_revision')::bigint;
 y:=public.registry_submit_identity_change_v2(gen_random_uuid(),m1,jsonb_build_object('first_name','EarlierProposal','last_name','EvidenceTest','parish','QA parish'),snapshot);
 oldca:=(y->>'case_id')::uuid;
 x:=public.registry_submit_identity_change_v2(gen_random_uuid(),m1,jsonb_build_object('first_name','CollisionTarget','last_name','SeparateName','parish','QA parish'),snapshot);
 ca:=(x->>'case_id')::uuid; v:=(x->>'version')::integer;
 PERFORM set_config('request.jwt.claim.sub',b::text,true);
 opts:=public.registry_get_review_evidence_options_v2(ca,v)->'options';
 SELECT jsonb_build_array(i-'source'||jsonb_build_object('disposition','correct_subject')) INTO ev FROM jsonb_array_elements(opts) i WHERE i->>'assignment_id'=ass1::text;
 BEGIN PERFORM public.registry_resolve_identity_review_with_evidence_v2(gen_random_uuid(),ca,v,'approve_identity_change',NULL,reason,ev); RAISE EXCEPTION 'Collision omitted'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 SELECT jsonb_agg(i-'source'||jsonb_build_object('disposition',CASE WHEN i->>'member_id'=m1::text THEN 'correct_subject' ELSE 'distinct_candidate' END) ORDER BY i->>'member_id') INTO ev FROM jsonb_array_elements(opts) i WHERE i->>'assignment_id' IN(ass1::text,ass2::text);
 x:=public.registry_resolve_identity_review_with_evidence_v2(gen_random_uuid(),ca,v,'approve_identity_change',NULL,reason,ev);
 IF x->>'status'<>'resolved' OR (public.registry_get_identity_subject_v2(m1)->>'identity_revision')::bigint<>oldrev+1 THEN RAISE EXCEPTION 'Correction not approved with complete dispositions %',x; END IF;
 IF (SELECT uid FROM public.members WHERE id=m1)<>snapshot->>'uid' THEN RAISE EXCEPTION 'UID changed'; END IF;
 RAISE NOTICE 'PASS S3A H03/M02: all collision dispositions required; identity revision incremented and UID preserved';
 -- Stale subject with matching old names must still fail: change back via independent correction.
 PERFORM set_config('request.jwt.claim.sub',a::text,true);
 snapshot:=public.registry_get_identity_subject_v2(m1);
 x:=public.registry_submit_identity_change_v2(gen_random_uuid(),m1,jsonb_build_object('first_name','HardeningA','last_name','EvidenceTest','parish','QA parish'),snapshot);
 ca:=(x->>'case_id')::uuid; v:=(x->>'version')::integer;
 PERFORM set_config('request.jwt.claim.sub',b::text,true);
 opts:=public.registry_get_review_evidence_options_v2(ca,v)->'options';
 SELECT jsonb_agg(i-'source'||jsonb_build_object('disposition','correct_subject')) INTO ev FROM jsonb_array_elements(opts) i WHERE i->>'assignment_id'=ass1::text;
 x:=public.registry_resolve_identity_review_with_evidence_v2(gen_random_uuid(),ca,v,'approve_identity_change',NULL,reason,ev);
 IF x->>'status'<>'resolved' THEN RAISE EXCEPTION 'Return correction failed %',x; END IF;
 IF (public.registry_get_identity_subject_v2(m1)->>'identity_revision')::bigint<>oldrev+2 THEN RAISE EXCEPTION 'ABA revision did not advance'; END IF;
 SELECT version INTO v FROM registry_private.identity_review_cases WHERE id=oldca;
 x:=public.registry_resolve_identity_review_with_evidence_v2(gen_random_uuid(),oldca,v,'approve_identity_change',NULL,reason,ev);
 IF x->>'status'<>'stale_subject' THEN RAISE EXCEPTION 'ABA historical case not rejected: %',x; END IF;
 BEGIN UPDATE public.members SET identity_revision=1 WHERE id=m1; RAISE EXCEPTION 'Revision manually reset'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RAISE NOTICE 'PASS S3A M02: second authorized edit advances revision; manual rollback forbidden';
 -- Legacy provenance gate protects original flags from ordinary terminal approval.
 INSERT INTO public.duplicate_flags(existing_member_id,incoming_data,resolved) VALUES(m1,payload,false) RETURNING id INTO legacy;
 PERFORM set_config('request.jwt.claim.sub',a::text,true);
 x:=public.registry_adopt_legacy_duplicate_v2(gen_random_uuid(),legacy);
 IF x->>'status'<>'review_required' THEN RAISE EXCEPTION 'Legacy test case not adopted: %',x; END IF;
 ca:=(x->>'case_id')::uuid; v:=(x->>'version')::integer;
 PERFORM set_config('request.jwt.claim.sub',b::text,true);
 IF public.registry_get_review_evidence_options_v2(ca,v)->>'legacy_provenance'<>'original_submitter_unknown' THEN RAISE EXCEPTION 'Legacy provenance concealed'; END IF;
 BEGIN PERFORM public.registry_resolve_identity_review_with_evidence_v2(gen_random_uuid(),ca,v,'discard',NULL,reason,'[]'); RAISE EXCEPTION 'Unknown historical submitter bypass'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 IF (SELECT resolved FROM public.duplicate_flags WHERE id=legacy) IS DISTINCT FROM false THEN RAISE EXCEPTION 'Legacy flag changed'; END IF;
 RAISE NOTICE 'PASS S3A H04: adopted legacy case explicitly unknown; terminal decision rejected';
 -- Old save with new assignment denied; verify notes update stays available.
 PERFORM set_config('request.jwt.claim.sub',a::text,true);
 BEGIN PERFORM public.registry_admin_member_write_v1('save',jsonb_build_object('member_id',m1,'memberships',jsonb_build_array(jsonb_build_object('ministry','Ministry of Altar Servers')))); RAISE EXCEPTION 'Legacy save added assignment'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 IF EXISTS(SELECT 1 FROM public.member_ministries WHERE member_id=m1 AND ministry='Ministry of Altar Servers') THEN RAISE EXCEPTION 'Legacy assignment added'; END IF;
 x:=public.registry_admin_member_write_v1('save',jsonb_build_object('member_id',m1,'notes','QA routine maintenance'));
 IF x->>'status' IS NULL AND NOT EXISTS(SELECT 1 FROM public.members WHERE id=m1 AND notes='QA routine maintenance') THEN RAISE EXCEPTION 'Routine metadata edit lost'; END IF;
 RAISE NOTICE 'PASS S3A M01: generic save cannot introduce new assignments; metadata maintenance remains';
 -- Exercise the authenticated role, not only the synthetic request subject.
 SET LOCAL ROLE authenticated;
 BEGIN UPDATE public.members SET notes='direct-bypass' WHERE id=m1; RAISE EXCEPTION 'Direct update permitted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN DELETE FROM public.members WHERE id=m1; RAISE EXCEPTION 'Direct delete permitted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN INSERT INTO public.member_ministries(member_id,ministry,status) VALUES(m1,'Ministry of Altar Servers','Pending Verification'); RAISE EXCEPTION 'Direct assignment permitted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN UPDATE public.duplicate_flags SET resolved=true WHERE id=legacy; RAISE EXCEPTION 'Direct legacy closure permitted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN TRUNCATE public.audit_logs; RAISE EXCEPTION 'Direct audit truncate permitted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RESET ROLE;
 RAISE NOTICE 'PASS S3A H01: direct authenticated role mutation paths rejected';
 RAISE NOTICE 'PASS S3A contract completed';
END $test$;
