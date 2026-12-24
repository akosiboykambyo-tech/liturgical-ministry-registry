-- Real PostgreSQL SQL-role checks with synthetic JWT subject emulation.
-- No GoTrue, PostgREST or genuine signed-session claim is made.
\set ON_ERROR_STOP on
SET plpgsql.check_asserts=on;
INSERT INTO auth.users(id) VALUES
 ('10000000-0000-0000-0000-000000000001'),('10000000-0000-0000-0000-000000000002'),
 ('10000000-0000-0000-0000-000000000003'),('10000000-0000-0000-0000-000000000004');
INSERT INTO registry_private.registration_administrators(user_id,active)
 SELECT id,true FROM auth.users WHERE id<>'10000000-0000-0000-0000-000000000003';
-- Submitter is deliberately also a reviewer: self-resolution must still fail.
INSERT INTO registry_private.identity_reviewer_grants(user_id,granted_by) VALUES
 ('10000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000002'),
 ('10000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000001');
DO $test$
DECLARE a uuid:='10000000-0000-0000-0000-000000000001';
 b uuid:='10000000-0000-0000-0000-000000000002';
 ordinary uuid:='10000000-0000-0000-0000-000000000003';
 no_review uuid:='10000000-0000-0000-0000-000000000004';
 p jsonb:='{"first_name":"Mariana","last_name":"Testname","parish":"Synthetic A","service_year":2026,"ministries":["Ministry of Liturgical Music"]}';
 q jsonb; out1 jsonb; o jsonb; case1 uuid; case2 uuid; case3 uuid; member1 uuid; member2 uuid;
 k uuid; r uuid; before_audit bigint; before_member bigint; before_mm bigint;
 reason text:='Verified synthetic existing evidence.';
BEGIN
 ASSERT current_database()='lmr_v2_disposable';
 ASSERT NOT has_function_privilege('anon','public.registry_submit_registration_v2(uuid,jsonb)','EXECUTE');
 ASSERT NOT has_schema_privilege('authenticated','registry_private','USAGE');
 ASSERT NOT has_table_privilege('authenticated','public.members','INSERT');
 ASSERT NOT has_table_privilege('authenticated','registry_private.identity_write_permits','INSERT');
 ASSERT NOT has_function_privilege('authenticated','registry_private.v2_create(uuid,jsonb,uuid,integer,jsonb)','EXECUTE');
 ASSERT registry_private.v2_name_normalize(U&'Mari\0301a')=registry_private.v2_name_normalize('María');
 ASSERT registry_private.v2_names_similar('Mariana','Mariane');
 ASSERT NOT registry_private.v2_names_similar('Batch1','Batch2');
 ASSERT NOT registry_private.v2_names_similar('Uy','Sy');

 -- Unauthorized and anonymous callers cannot create or read review information.
 SET LOCAL ROLE anon;
 BEGIN PERFORM public.registry_submit_registration_v2(gen_random_uuid(),p);
 RAISE EXCEPTION 'anon unexpectedly allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RESET ROLE;
 PERFORM set_config('request.jwt.claim.sub',ordinary::text,true);
 SET LOCAL ROLE authenticated;
 BEGIN PERFORM public.registry_submit_registration_v2(gen_random_uuid(),p);
 RAISE EXCEPTION 'ordinary unexpectedly allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.registry_list_identity_reviews_v2(10,NULL);
 RAISE EXCEPTION 'ordinary read allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RESET ROLE;
 ASSERT (SELECT count(*) FROM public.members)=0;
 RAISE NOTICE 'PASS: unauthorized, anonymous, privileges and matcher checks';

 PERFORM set_config('request.jwt.claim.sub',a::text,true);
 k:=gen_random_uuid();
 SET LOCAL ROLE authenticated;
 out1:=public.registry_submit_registration_v2(k,p);
 ASSERT out1->>'status'='created';
 member1:=(out1->>'member_id')::uuid;
 ASSERT out1->>'uid' ~ '^LMD-2026-';
 ASSERT public.registry_submit_registration_v2(k,p)=out1;
 ASSERT public.registry_get_registration_outcome_v2(k)=out1;
 BEGIN PERFORM public.registry_submit_registration_v2(k,p||'{"parish":"Different"}');
 RAISE EXCEPTION 'changed replay allowed'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM public.registry_admin_member_write_v1('create',p);
 RAISE EXCEPTION 'legacy direct create allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.registry_admin_member_write_v1('save',jsonb_build_object('member_id',member1,'first_name','Altered'));
 RAISE EXCEPTION 'legacy changed identity allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN INSERT INTO public.members(first_name,last_name,parish,ministries,service_year) VALUES('Direct','Attempt','Synthetic A',ARRAY['Ministry of Liturgical Music'],2026);
 RAISE EXCEPTION 'direct insert allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RESET ROLE;
 ASSERT (SELECT count(*) FROM public.members)=1;
 ASSERT (SELECT count(*) FROM public.member_ministries)=1;
 ASSERT (SELECT count(*) FROM public.audit_logs)=2;
 ASSERT (SELECT count(*) FROM registry_private.identity_write_permits)=0;
 -- Preserve real validity trigger and verified fixture evidence.
 UPDATE public.member_ministries SET status='New',start_date='2026-11-01',expiration_date='2027-11-01' WHERE member_id=member1;
 PERFORM registry_private.registry_sync_member_mirror_v1(member1);
 SELECT count(*) INTO before_audit FROM public.audit_logs;
 RAISE NOTICE 'PASS: unique UID, request replay, legacy and direct writes blocked';

 SET LOCAL ROLE authenticated;
 o:=public.registry_submit_registration_v2(gen_random_uuid(),p);
 ASSERT o->>'status'='review_required';
 case1:=(o->>'case_id')::uuid;
 ASSERT public.registry_get_identity_review_v2(case1)->'candidates'->0->>'match_kind'='exact';
 BEGIN PERFORM public.registry_resolve_identity_review_v2(gen_random_uuid(),case1,1,'different_person',NULL,reason);
 RAISE EXCEPTION 'self approval allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RESET ROLE;
 ASSERT (SELECT count(*) FROM public.members)=1;
 ASSERT (SELECT count(*) FROM public.audit_logs)=before_audit;
 PERFORM set_config('request.jwt.claim.sub',no_review::text,true);
 SET LOCAL ROLE authenticated;
 BEGIN PERFORM public.registry_resolve_identity_review_v2(gen_random_uuid(),case1,1,'different_person',NULL,reason);
 RAISE EXCEPTION 'ungranted reviewer allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RESET ROLE;
 PERFORM set_config('request.jwt.claim.sub',b::text,true);
 SET LOCAL ROLE authenticated;
 ASSERT public.registry_get_registration_outcome_v2(k)->>'status'='not_found';
 r:=gen_random_uuid();
 o:=public.registry_resolve_identity_review_v2(r,case1,1,'different_person',NULL,reason);
 ASSERT o->>'status'='resolved';
 member2:=(o->>'member_id')::uuid;
 ASSERT member1<>member2;
 ASSERT public.registry_resolve_identity_review_v2(r,case1,1,'different_person',NULL,reason)=o;
 BEGIN PERFORM public.registry_resolve_identity_review_v2(gen_random_uuid(),case1,1,'different_person',NULL,reason);
 RAISE EXCEPTION 'terminal case replay allowed'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 RESET ROLE;
 ASSERT (SELECT count(*) FROM public.members WHERE first_name='Mariana' AND last_name='Testname' AND parish='Synthetic A')=2;
 ASSERT (SELECT count(DISTINCT uid) FROM public.members)=2;
 ASSERT (SELECT status FROM public.member_ministries WHERE member_id=member2)='Pending Verification';
 RAISE NOTICE 'PASS: independent reviewer, exact collision, legitimate identical names, one-time resolution';

 -- Existing verified assignment untouched when another ministry is linked.
 PERFORM set_config('request.jwt.claim.sub',a::text,true);
 q:=p||'{"ministries":["Ministry of Lectors and Commentators","Ministry of Liturgical Music"]}';
 SET LOCAL ROLE authenticated;
 o:=public.registry_submit_registration_v2(gen_random_uuid(),q);
 case2:=(o->>'case_id')::uuid;
 ASSERT jsonb_array_length(public.registry_get_identity_review_v2(case2)->'candidates')=2;
 RESET ROLE;
 PERFORM set_config('request.jwt.claim.sub',b::text,true);
 SET LOCAL ROLE authenticated;
 o:=public.registry_resolve_identity_review_v2(gen_random_uuid(),case2,1,'same_person',member1,reason);
 ASSERT o->>'status'='resolved' AND (o->>'member_id')::uuid=member1;
 RESET ROLE;
 ASSERT (SELECT count(*) FROM public.members)=2;
 ASSERT (SELECT count(*) FROM public.member_ministries WHERE member_id=member1)=2;
 ASSERT EXISTS(SELECT 1 FROM public.member_ministries WHERE member_id=member1 AND ministry='Ministry of Liturgical Music'
 AND status='New' AND expiration_date='2027-11-01');
 ASSERT EXISTS(SELECT 1 FROM public.member_ministries WHERE member_id=member1 AND ministry='Ministry of Lectors and Commentators' AND status='Pending Verification');
 RAISE NOTICE 'PASS: same-person reconciliation preserves verified evidence';

 -- Cross-parish case cannot silently transfer; a later related case makes it stale.
 PERFORM set_config('request.jwt.claim.sub',a::text,true);
 SET LOCAL ROLE authenticated;
 o:=public.registry_submit_registration_v2(gen_random_uuid(),p||'{"parish":"Synthetic B"}');
 case1:=(o->>'case_id')::uuid;
 ASSERT public.registry_get_identity_review_v2(case1)->'candidates'->0->>'match_kind'='cross_parish';
 o:=public.registry_submit_registration_v2(gen_random_uuid(),p||'{"first_name":"Mariane"}');
 case3:=(o->>'case_id')::uuid;
 ASSERT public.registry_get_identity_review_v2(case3)->'candidates'->0->>'match_kind'='similar';
 RESET ROLE;
 SELECT count(*) INTO before_member FROM public.members;
 SELECT count(*) INTO before_mm FROM public.member_ministries;
 SELECT count(*) INTO before_audit FROM public.audit_logs;
 PERFORM set_config('request.jwt.claim.sub',b::text,true);
 SET LOCAL ROLE authenticated;
 o:=public.registry_resolve_identity_review_v2(gen_random_uuid(),case1,1,'same_person',member1,reason);
 ASSERT o->>'status'='stale' AND (o->>'version')::int=2;
 BEGIN PERFORM public.registry_resolve_identity_review_v2(gen_random_uuid(),case1,2,'same_person',member1,reason);
 RAISE EXCEPTION 'cross-parish merge allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 o:=public.registry_resolve_identity_review_v2(gen_random_uuid(),case1,2,'refer_transfer',NULL,reason);
 ASSERT o->>'status'='referred';
 BEGIN PERFORM public.registry_resolve_identity_review_v2(gen_random_uuid(),case1,3,'different_person',NULL,reason);
 RAISE EXCEPTION 'referred create allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 o:=public.registry_resolve_identity_review_v2(gen_random_uuid(),case3,1,'hold',NULL,reason);
 ASSERT o->>'status'='held';
 o:=public.registry_resolve_identity_review_v2(gen_random_uuid(),case3,(o->>'version')::int,'discard',NULL,reason);
 ASSERT o->>'status'='discarded';
 RESET ROLE;
 ASSERT (SELECT count(*) FROM public.members)=before_member;
 ASSERT (SELECT count(*) FROM public.member_ministries)=before_mm;
 ASSERT (SELECT count(*) FROM public.audit_logs)=before_audit;
 RAISE NOTICE 'PASS: fuzzy and cross-parish detection, stale refresh, referral, hold and discard';

 -- Invalid payload / immutable evidence / revoked capability.
 PERFORM set_config('request.jwt.claim.sub',a::text,true);
 SET LOCAL ROLE authenticated;
 BEGIN PERFORM public.registry_submit_registration_v2(gen_random_uuid(),p||'{"ministries":["Unapproved"]}');
 RAISE EXCEPTION 'invalid ministry accepted'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM public.registry_submit_registration_v2(gen_random_uuid(),p||'{"skip_duplicate_check":true}');
 RAISE EXCEPTION 'unapproved field accepted'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 RESET ROLE;
 BEGIN UPDATE registry_private.identity_review_events SET reason='tampered';
 RAISE EXCEPTION 'history updated'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 UPDATE registry_private.identity_reviewer_grants SET active=false,revoked_at=now(),revoked_by=a WHERE user_id=b;
 PERFORM set_config('request.jwt.claim.sub',b::text,true);
 SET LOCAL ROLE authenticated;
 BEGIN PERFORM public.registry_resolve_identity_review_v2(gen_random_uuid(),case1,3,'discard',NULL,reason);
 RAISE EXCEPTION 'revoked reviewer allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RESET ROLE;
 UPDATE registry_private.registration_administrators SET active=false,revoked_at=now() WHERE user_id=a;
 PERFORM set_config('request.jwt.claim.sub',a::text,true);
 SET LOCAL ROLE authenticated;
 BEGIN PERFORM public.registry_submit_registration_v2(k,p);
 RAISE EXCEPTION 'revoked actor replay allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RESET ROLE;
 ASSERT (SELECT count(*) FROM public.members)=before_member;
 ASSERT (SELECT count(*) FROM registry_private.identity_write_permits)=0;
 ASSERT (SELECT count(*) FROM public.duplicate_flags)=0;
 -- Restore synthetic actor for two-session test only.
 UPDATE registry_private.registration_administrators SET active=true,revoked_at=NULL WHERE user_id=a;
 RAISE NOTICE 'PASS: strict payload, immutable events, immediate revocation, no residual permit';
END $test$;

-- Failure injection: error after the member INSERT must roll back permit, UID,
-- assignments, audit and request outcome; no persistent partial registration.
CREATE FUNCTION public.v2_test_assignment_failure() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN RAISE EXCEPTION 'synthetic failure' USING ERRCODE='P0001'; END $$;
CREATE TRIGGER v2_test_assignment_failure BEFORE INSERT ON public.member_ministries
FOR EACH ROW EXECUTE FUNCTION public.v2_test_assignment_failure();
DO $atomic$
DECLARE k uuid:=gen_random_uuid(); m bigint; l bigint; e bigint; q bigint;
BEGIN
 SELECT count(*) INTO m FROM public.members; SELECT count(*) INTO l FROM public.member_ministries;
 SELECT count(*) INTO e FROM public.audit_logs; SELECT count(*) INTO q FROM registry_private.registration_requests;
 PERFORM set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000001',true);
 SET LOCAL ROLE authenticated;
 BEGIN
  PERFORM public.registry_submit_registration_v2(k,'{"first_name":"Rollback","last_name":"Fixture","parish":"Synthetic Z","service_year":2026,"ministries":["Mother Butler Guild"]}');
  RAISE EXCEPTION 'failure not triggered' USING ERRCODE='XX000';
 EXCEPTION WHEN raise_exception THEN NULL; END;
 RESET ROLE;
 ASSERT (SELECT count(*) FROM public.members)=m;
 ASSERT (SELECT count(*) FROM public.member_ministries)=l;
 ASSERT (SELECT count(*) FROM public.audit_logs)=e;
 ASSERT (SELECT count(*) FROM registry_private.registration_requests)=q;
 ASSERT (SELECT count(*) FROM registry_private.identity_write_permits)=0;
 RAISE NOTICE 'PASS: forced assignment failure rolls back all business writes';
END $atomic$;
DROP TRIGGER v2_test_assignment_failure ON public.member_ministries;
DROP FUNCTION public.v2_test_assignment_failure();

BEGIN ISOLATION LEVEL REPEATABLE READ;
DO $isolation$
BEGIN
 PERFORM set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000001',true);
 SET LOCAL ROLE authenticated;
 BEGIN
 PERFORM public.registry_submit_registration_v2(gen_random_uuid(),'{"first_name":"Isolation","last_name":"Fixture","parish":"Synthetic Z","service_year":2026,"ministries":["Mother Butler Guild"]}');
 RAISE EXCEPTION 'unsupported isolation allowed'; EXCEPTION WHEN SQLSTATE '25001' THEN NULL; END;
 RESET ROLE;
 RAISE NOTICE 'PASS: unsupported isolation rejected';
END $isolation$;
ROLLBACK;
