-- Disposable SQL role simulation; not actual Supabase signed-session proof.
\set ON_ERROR_STOP on
SET plpgsql.check_asserts=on;
UPDATE registry_private.identity_reviewer_grants SET active=true,revoked_at=NULL,revoked_by=NULL
WHERE user_id='10000000-0000-0000-0000-000000000002';
DO $s2$
DECLARE a uuid:='10000000-0000-0000-0000-000000000001';
 b uuid:='10000000-0000-0000-0000-000000000002';
 ordinary uuid:='10000000-0000-0000-0000-000000000003';
 p jsonb:='{"first_name":"Correction","last_name":"Example","parish":"Synthetic A","service_year":2026,"ministries":["Mother Butler Guild"]}';
 q jsonb; o jsonb; old jsonb; u jsonb; old_member jsonb; assignments jsonb; mid uuid; c1 uuid; c2 uuid; c3 uuid;
 k uuid; k2 uuid; batch uuid; caseid uuid; flag uuid; invalidflag uuid; closedflag uuid; otherflag uuid;
 original_flag jsonb; raw jsonb; n bigint; e bigint; before_rows bigint; h text:=repeat('b',64);
 why text:='Existing synthetic evidence independently reviewed.';
BEGIN
 ASSERT NOT has_function_privilege('anon','public.registry_submit_identity_change_v2(uuid,uuid,jsonb,jsonb)','EXECUTE');
 ASSERT NOT has_function_privilege('anon','public.registry_submit_batch_v2(uuid,text,text,integer,jsonb)','EXECUTE');
 ASSERT NOT has_function_privilege('authenticated','registry_private.v2_submit_create(uuid,jsonb,text)','EXECUTE');
 ASSERT NOT has_table_privilege('authenticated','registry_private.v2_import_rows','INSERT');
 PERFORM set_config('request.jwt.claim.sub',a::text,true);
 SET LOCAL ROLE authenticated;
 o:=public.registry_submit_registration_v2(gen_random_uuid(),p);
 ASSERT o->>'status'='created';
 mid:=(o->>'member_id')::uuid;
 old:=public.registry_get_identity_subject_v2(mid);
 k:=gen_random_uuid();
 o:=public.registry_submit_identity_change_v2(k,mid,old-'uid'-'member_id',old);
 ASSERT o->>'status'='unchanged';
 ASSERT public.registry_get_registration_outcome_v2(k)=o;
 RESET ROLE;
 UPDATE public.member_ministries SET status='New',start_date='2026-11-01',expiration_date='2027-11-01' WHERE member_id=mid;
 PERFORM registry_private.registry_sync_member_mirror_v1(mid);
 SELECT to_jsonb(m) INTO old_member FROM public.members m WHERE id=mid;
 SELECT jsonb_agg(to_jsonb(m) ORDER BY m.id) INTO assignments FROM public.member_ministries m WHERE member_id=mid;
 SELECT count(*) INTO e FROM public.audit_logs;
 SET LOCAL ROLE authenticated;
 q:=(old-'uid'-'member_id')||'{"first_name":"Corrected"}';
 k:=gen_random_uuid();
 o:=public.registry_submit_identity_change_v2(k,mid,q,old);
 ASSERT o->>'status'='review_required';
 c1:=(o->>'case_id')::uuid;
 ASSERT public.registry_submit_identity_change_v2(k,mid,q,old)=o;
 ASSERT public.registry_get_identity_review_v2(c1)->>'operation'='identity_update';
 ASSERT public.registry_get_identity_review_v2(c1)->'subject'=old;
 ASSERT jsonb_array_length(public.registry_get_identity_review_v2(c1)->'candidates')=0;
 BEGIN PERFORM public.registry_resolve_identity_review_v2(gen_random_uuid(),c1,1,'approve_identity_change',NULL,why);
 RAISE EXCEPTION 'self correction accepted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.registry_admin_member_write_v1('save',jsonb_build_object('member_id',mid,'first_name','Bypass'));
 RAISE EXCEPTION 'legacy correction accepted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RESET ROLE;
 ASSERT (SELECT count(*) FROM public.audit_logs)=e;
 PERFORM set_config('request.jwt.claim.sub',b::text,true);
 SET LOCAL ROLE authenticated;
 BEGIN PERFORM public.registry_resolve_identity_review_v2(gen_random_uuid(),c1,1,'different_person',NULL,why);
 RAISE EXCEPTION 'wrong decision accepted'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 k:=gen_random_uuid();
 o:=public.registry_resolve_identity_review_v2(k,c1,1,'approve_identity_change',NULL,why);
 ASSERT o->>'status'='resolved' AND (o->>'member_id')::uuid=mid;
 ASSERT public.registry_resolve_identity_review_v2(k,c1,1,'approve_identity_change',NULL,why)=o;
 u:=public.registry_get_identity_subject_v2(mid);
 ASSERT u->>'first_name'='Corrected' AND u->>'uid'=old->>'uid';
 RESET ROLE;
 ASSERT (SELECT to_jsonb(m)-'first_name'-'updated_at' FROM public.members m WHERE id=mid)=old_member-'first_name'-'updated_at';
 ASSERT (SELECT jsonb_agg(to_jsonb(m) ORDER BY m.id) FROM public.member_ministries m WHERE member_id=mid)=assignments;
 ASSERT (SELECT count(*) FROM public.audit_logs)=e+1;
 ASSERT (SELECT count(*) FROM registry_private.identity_write_permits)=0;
 RAISE NOTICE 'PASS S2: no-op and independent approved spelling correction, immutable UID and evidence, one audit, replay';

 -- Two competing corrections on the same identity; stale revision cannot overwrite.
 PERFORM set_config('request.jwt.claim.sub',a::text,true);
 SET LOCAL ROLE authenticated;
 o:=public.registry_submit_identity_change_v2(gen_random_uuid(),mid,(u-'uid'-'member_id')||'{"first_name":"Revised"}',u);
 c1:=(o->>'case_id')::uuid;
 o:=public.registry_submit_identity_change_v2(gen_random_uuid(),mid,(u-'uid'-'member_id')||'{"first_name":"Alternate"}',u);
 c2:=(o->>'case_id')::uuid;
 RESET ROLE;
 PERFORM set_config('request.jwt.claim.sub',b::text,true);
 SET LOCAL ROLE authenticated;
 o:=public.registry_resolve_identity_review_v2(gen_random_uuid(),c1,1,'approve_identity_change',NULL,why);
 ASSERT o->>'status'='stale';
 o:=public.registry_resolve_identity_review_v2(gen_random_uuid(),c1,(o->>'version')::int,'approve_identity_change',NULL,why);
 ASSERT o->>'status'='resolved';
 o:=public.registry_resolve_identity_review_v2(gen_random_uuid(),c2,1,'approve_identity_change',NULL,why);
 ASSERT o->>'status'='stale_subject';
 u:=public.registry_get_identity_subject_v2(mid);
 ASSERT u->>'first_name'='Revised';
 RESET ROLE;
 PERFORM set_config('request.jwt.claim.sub',a::text,true);
 SET LOCAL ROLE authenticated;
 o:=public.registry_submit_identity_change_v2(gen_random_uuid(),mid,(old-'uid'-'member_id'),old);
 ASSERT o->>'status'='stale_subject';
 o:=public.registry_submit_identity_change_v2(gen_random_uuid(),mid,(u-'uid'-'member_id')||'{"parish":"Synthetic B"}',u);
 ASSERT o->>'status'='referred';
 c3:=(o->>'case_id')::uuid;
 RESET ROLE;
 PERFORM set_config('request.jwt.claim.sub',b::text,true);
 SET LOCAL ROLE authenticated;
 BEGIN PERFORM public.registry_resolve_identity_review_v2(gen_random_uuid(),c3,1,'approve_identity_change',NULL,why);
 RAISE EXCEPTION 'transfer approved through correction'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 ASSERT public.registry_get_identity_subject_v2(mid)->>'parish'='Synthetic A';
 RESET ROLE;
 RAISE NOTICE 'PASS S2: competing corrections refresh, stale subject rejection, referral cannot change parish';

 -- Chunked batch: same name/parish but different ministry remains two source rows.
 PERFORM set_config('request.jwt.claim.sub',a::text,true);
 q:=p||'{"first_name":"Bulk","last_name":"Roster"}';
 raw:=jsonb_build_array(jsonb_build_object('row_number',1,'data',q),
 jsonb_build_object('row_number',2,'data',q||'{"ministries":["Ministry of Liturgical Music"]}'),
 jsonb_build_object('row_number',3,'data',q||'{"ministries":["Unapproved"]}'));
 k:=gen_random_uuid();
 SET LOCAL ROLE authenticated;
 o:=public.registry_submit_batch_v2(k,h,'synthetic.csv',4,raw);
 batch:=(o->>'batch_id')::uuid;
 ASSERT o->'rows'->0->'outcome'->>'status'='created';
 ASSERT o->'rows'->1->'outcome'->>'status'='review_required';
 ASSERT o->'rows'->2->'outcome'->>'status'='rejected';
 ASSERT o->'summary'->>'status'='processing' AND (o->'summary'->>'not_submitted')::int=1;
 caseid:=(o->'rows'->1->'outcome'->>'case_id')::uuid;
 ASSERT public.registry_get_identity_review_v2(caseid)->>'source'='csv';
 ASSERT public.registry_submit_batch_v2(k,h,'synthetic.csv',4,raw)=o;
 ASSERT public.registry_submit_batch_v2(gen_random_uuid(),h,'synthetic.csv',4,raw)->'rows'=o->'rows';
 BEGIN PERFORM public.registry_submit_batch_v2(gen_random_uuid(),h,'synthetic.csv',4,jsonb_build_array(jsonb_build_object('row_number',1,'data',q||'{"first_name":"Changed"}')));
 RAISE EXCEPTION 'row overwrite accepted'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM public.registry_submit_batch_v2(k,h,'synthetic.csv',4,jsonb_build_array(jsonb_build_object('row_number',4,'data',q)));
 RAISE EXCEPTION 'chunk request replay accepted'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 k2:=gen_random_uuid();
 o:=public.registry_submit_batch_v2(k2,h,'synthetic.csv',4,jsonb_build_array(jsonb_build_object('row_number',4,'data',q||'{"first_name":"Other","last_name":"Unrelated"}')));
 ASSERT o->'summary'->>'status'='completed' AND (o->'summary'->>'created')::int=2;
 ASSERT (o->'summary'->>'review_required')::int=1 AND (o->'summary'->>'rejected')::int=1 AND (o->'summary'->>'not_submitted')::int=0;
 ASSERT jsonb_array_length(public.registry_get_batch_outcome_v2(batch,0,2)->'rows')=2;
 ASSERT jsonb_array_length(public.registry_get_batch_outcome_v2(batch,2,2)->'rows')=2;
 RESET ROLE;
 ASSERT (SELECT count(*) FROM registry_private.v2_import_rows WHERE batch_id=batch)=4;
 ASSERT (SELECT unique_inserted FROM public.import_batches WHERE id=batch)=2;
 ASSERT (SELECT duplicates_routed FROM public.import_batches WHERE id=batch)=1;
 ASSERT (SELECT count(*) FROM public.members WHERE first_name='Bulk' AND last_name='Roster')=1;
 ASSERT (SELECT count(*) FROM public.member_ministries mm JOIN public.members m ON m.id=mm.member_id WHERE m.first_name='Bulk' AND m.last_name='Roster')=1;
 PERFORM set_config('request.jwt.claim.sub',b::text,true);
 SET LOCAL ROLE authenticated;
 ASSERT public.registry_get_batch_outcome_v2(batch,0,100)->>'status'='not_found';
 BEGIN PERFORM public.registry_submit_batch_v2(gen_random_uuid(),h,'synthetic.csv',4,raw);
 RAISE EXCEPTION 'cross-actor batch reuse'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RESET ROLE;
 RAISE NOTICE 'PASS S2: chunk ledger, mixed outcomes, no automatic name grouping, retry, conflict, final counts and owner scope';

 -- Legacy flags: seed synthetic historical rows as operator only.
 raw:=p||'{"first_name":"Revised","matchType":"exact","similarity":1}';
 INSERT INTO public.duplicate_flags(existing_member_id,incoming_data,resolved) VALUES(mid,raw,false) RETURNING id INTO flag;
 INSERT INTO public.duplicate_flags(existing_member_id,incoming_data,resolved) VALUES(mid,'{"legacy":"unsupported"}',false) RETURNING id INTO invalidflag;
 INSERT INTO public.duplicate_flags(existing_member_id,incoming_data,resolved) VALUES(mid,raw,true) RETURNING id INTO closedflag;
 INSERT INTO public.duplicate_flags(existing_member_id,incoming_data,resolved) VALUES(mid,raw||'{"first_name":"Unmatched","last_name":"Unrelated"}',false) RETURNING id INTO otherflag;
 SELECT to_jsonb(f) INTO original_flag FROM public.duplicate_flags f WHERE id=flag;
 PERFORM set_config('request.jwt.claim.sub',a::text,true);
 SET LOCAL ROLE authenticated;
 ASSERT jsonb_array_length(public.registry_list_legacy_duplicate_flags_v2(NULL,100))=3;
 o:=public.registry_adopt_legacy_duplicate_v2(gen_random_uuid(),invalidflag);
 ASSERT o->>'status'='legacy_needs_manual_review';
 o:=public.registry_adopt_legacy_duplicate_v2(gen_random_uuid(),otherflag);
 ASSERT o->>'status'='legacy_needs_manual_review';
 o:=public.registry_adopt_legacy_duplicate_v2(gen_random_uuid(),closedflag);
 ASSERT o->>'status'='legacy_already_closed';
 k:=gen_random_uuid();
 o:=public.registry_adopt_legacy_duplicate_v2(k,flag);
 ASSERT o->>'status'='review_required';
 caseid:=(o->>'case_id')::uuid;
 ASSERT public.registry_adopt_legacy_duplicate_v2(k,flag)=o;
 ASSERT public.registry_adopt_legacy_duplicate_v2(gen_random_uuid(),flag)->>'case_id'=caseid::text;
 ASSERT public.registry_get_identity_review_v2(caseid)->>'legacy_flag_id'=flag::text;
 BEGIN PERFORM public.registry_resolve_identity_review_v2(gen_random_uuid(),caseid,1,'discard',NULL,why);
 RAISE EXCEPTION 'legacy adopter self-resolved'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RESET ROLE;
 ASSERT (SELECT to_jsonb(f) FROM public.duplicate_flags f WHERE id=flag)=original_flag;
 PERFORM set_config('request.jwt.claim.sub',b::text,true);
 SET LOCAL ROLE authenticated;
 o:=public.registry_resolve_identity_review_v2(gen_random_uuid(),caseid,1,'same_person',mid,why);
 ASSERT o->>'status'='resolved';
 RESET ROLE;
 ASSERT (SELECT to_jsonb(f)-'resolved' FROM public.duplicate_flags f WHERE id=flag)=original_flag-'resolved';
 ASSERT (SELECT resolved FROM public.duplicate_flags WHERE id=flag);
 ASSERT NOT (SELECT resolved FROM public.duplicate_flags WHERE id=invalidflag);
 ASSERT NOT (SELECT resolved FROM public.duplicate_flags WHERE id=otherflag);
 ASSERT (SELECT count(*) FROM public.duplicate_flags)=4;
 RAISE NOTICE 'PASS S2: valid legacy adoption, idempotency, independent resolution, malformed and historically closed preservation';

 -- Block old identity/reconciliation entrypoints; unrelated saves remain possible.
 PERFORM set_config('request.jwt.claim.sub',a::text,true);
 SET LOCAL ROLE authenticated;
 FOREACH h IN ARRAY ARRAY['create','create_batch','merge','flag_duplicate','import_begin','import_finish','delete'] LOOP
  BEGIN PERFORM public.registry_admin_member_write_v1(h,jsonb_build_object('member_id',mid));
  RAISE EXCEPTION 'legacy action unexpectedly accepted: %',h; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 END LOOP;
 o:=public.registry_admin_member_write_v1('save',jsonb_build_object('member_id',mid,'notes','Synthetic unrelated metadata edit'));
 ASSERT o->>'saved'='true';
 RESET ROLE;
 ASSERT (SELECT notes FROM public.members WHERE id=mid)='Synthetic unrelated metadata edit';
 PERFORM set_config('request.jwt.claim.sub',ordinary::text,true);
 SET LOCAL ROLE authenticated;
 BEGIN PERFORM public.registry_get_identity_subject_v2(mid);
 RAISE EXCEPTION 'ordinary subject read'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.registry_list_legacy_duplicate_flags_v2(NULL,10);
 RAISE EXCEPTION 'ordinary legacy read'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.registry_submit_batch_v2(gen_random_uuid(),repeat('c',64),'x.csv',4,raw);
 RAISE EXCEPTION 'ordinary batch write'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RESET ROLE;
 ASSERT (SELECT count(*) FROM registry_private.identity_write_permits)=0;
 RAISE NOTICE 'PASS S2: legacy identity routes closed; unrelated metadata allowed; unauthorized reads/writes denied';
END $s2$;

-- Unexpected DB failure rolls back prior successful rows in the same chunk.
CREATE FUNCTION public.v2_test_chunk_failure() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN IF NEW.ministry='Ministry of Liturgical Music' THEN RAISE EXCEPTION 'synthetic chunk failure'; END IF; RETURN NEW; END $$;
CREATE TRIGGER v2_test_chunk_failure BEFORE INSERT ON public.member_ministries
FOR EACH ROW EXECUTE FUNCTION public.v2_test_chunk_failure();
DO $atomic$
DECLARE m bigint; a bigint; i bigint; l bigint; r bigint; k uuid:=gen_random_uuid();
 p jsonb:='{"first_name":"AtomicFirst","last_name":"ChunkFixture","parish":"Synthetic Z","service_year":2026,"ministries":["Mother Butler Guild"]}';
 q jsonb:='{"first_name":"AtomicSecond","last_name":"DifferentFixture","parish":"Synthetic Z","service_year":2026,"ministries":["Ministry of Liturgical Music"]}';
BEGIN
 SELECT count(*) INTO m FROM public.members; SELECT count(*) INTO a FROM public.audit_logs;
 SELECT count(*) INTO i FROM public.import_batches; SELECT count(*) INTO l FROM public.member_ministries;
 SELECT count(*) INTO r FROM registry_private.registration_requests;
 PERFORM set_config('request.jwt.claim.sub','10000000-0000-0000-0000-000000000001',true);
 SET LOCAL ROLE authenticated;
 BEGIN
 PERFORM public.registry_submit_batch_v2(k,repeat('d',64),'atomic.csv',2,jsonb_build_array(jsonb_build_object('row_number',1,'data',p),jsonb_build_object('row_number',2,'data',q)));
 RAISE EXCEPTION 'expected chunk failure not triggered' USING ERRCODE='XX000';
 EXCEPTION WHEN raise_exception THEN NULL; END;
 RESET ROLE;
 ASSERT (SELECT count(*) FROM public.members)=m;
 ASSERT (SELECT count(*) FROM public.audit_logs)=a;
 ASSERT (SELECT count(*) FROM public.import_batches)=i;
 ASSERT (SELECT count(*) FROM public.member_ministries)=l;
 ASSERT (SELECT count(*) FROM registry_private.registration_requests)=r;
 ASSERT (SELECT count(*) FROM registry_private.identity_write_permits)=0;
 RAISE NOTICE 'PASS S2: unexpected second-row failure rolls back whole chunk and all evidence';
END $atomic$;
DROP TRIGGER v2_test_chunk_failure ON public.member_ministries;
DROP FUNCTION public.v2_test_chunk_failure();
