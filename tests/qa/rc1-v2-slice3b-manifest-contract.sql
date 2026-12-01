-- Disposable SQL-role contract; parser created the fixtures from actual CSV bytes.
\set ON_ERROR_STOP on
DO $test$
DECLARE a uuid:='30000000-0000-0000-0000-000000000001'; b uuid:='30000000-0000-0000-0000-000000000002';
 c uuid:='30000000-0000-0000-0000-000000000003'; d uuid:='30000000-0000-0000-0000-000000000004';
 e uuid:='30000000-0000-0000-0000-000000000005';
 mid uuid; bid uuid; third uuid; big uuid; rec uuid; k uuid; x jsonb; y jsonb; before_rows jsonb; old_count bigint;
 why text:='Synthetic recovery of incomplete batch after owner access revoked.';
BEGIN
 SELECT id,batch_id INTO mid,bid FROM registry_private.v2_csv_manifests WHERE file_name='manifest-recovery.csv';
 SELECT id INTO third FROM registry_private.v2_csv_manifests WHERE file_name='manifest-third.csv';
 SELECT id INTO big FROM registry_private.v2_csv_manifests WHERE file_name='manifest-3000.csv';
 IF mid IS NULL OR third IS NULL OR big IS NULL THEN RAISE EXCEPTION 'Missing manifest fixture'; END IF;
 IF has_function_privilege('authenticated','registry_private.v2_issue_fixture_csv_manifest(uuid,text,bytea,jsonb)','EXECUTE')
 OR has_function_privilege('service_role','registry_private.v2_issue_fixture_csv_manifest(uuid,text,bytea,jsonb)','EXECUTE')
 OR has_function_privilege('authenticated','registry_private.v2_manifest_batch_core(uuid,text,text,integer,jsonb)','EXECUTE')
 OR has_table_privilege('authenticated','registry_private.v2_csv_manifest_rows','UPDATE')
 OR has_function_privilege('anon','public.registry_submit_manifest_chunk_v2(uuid,uuid,integer[])','EXECUTE')
 THEN RAISE EXCEPTION 'Manifest trust boundary privilege leak'; END IF;
 PERFORM set_config('request.jwt.claim.sub',a::text,true);
 SET LOCAL ROLE authenticated;
 BEGIN PERFORM public.registry_submit_batch_v2(gen_random_uuid(),repeat('a',64),'forged.csv',1,'[]'); RAISE EXCEPTION 'Raw batch bypass'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN PERFORM public.registry_submit_manifest_chunk_v2(gen_random_uuid(),mid,ARRAY[1,1]); RAISE EXCEPTION 'Duplicate ordinal accepted'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM public.registry_submit_manifest_chunk_v2(gen_random_uuid(),mid,ARRAY[5]); RAISE EXCEPTION 'Out-of-manifest ordinal'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 BEGIN PERFORM public.registry_submit_manifest_chunk_v2(gen_random_uuid(),big,ARRAY(SELECT generate_series(1,101))); RAISE EXCEPTION 'Oversized chunk accepted'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 k:=gen_random_uuid();
 x:=public.registry_submit_manifest_chunk_v2(k,mid,ARRAY[3,2,1]);
 IF x->'rows'->0->'outcome'->>'status'<>'created' OR x->'rows'->1->'outcome'->>'status'<>'review_required'
 OR x->'rows'->2->'outcome'->>'status'<>'rejected' OR (x->'summary'->>'not_submitted')::int<>1
 THEN RAISE EXCEPTION 'Unexpected mixed outcomes %',x; END IF;
 IF public.registry_submit_manifest_chunk_v2(k,mid,ARRAY[1,2,3])<>x THEN RAISE EXCEPTION 'Canonical request replay changed'; END IF;
 y:=public.registry_submit_manifest_chunk_v2(gen_random_uuid(),mid,ARRAY[1,2,3]);
 IF y->'rows'<>x->'rows' THEN RAISE EXCEPTION 'Row replay changed'; END IF;
 BEGIN PERFORM public.registry_submit_manifest_chunk_v2(k,mid,ARRAY[4]); RAISE EXCEPTION 'Request key reused'; EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
 RESET ROLE;
 SELECT jsonb_agg(to_jsonb(r) ORDER BY row_number) INTO before_rows FROM registry_private.v2_import_rows r WHERE batch_id=bid;
 SELECT count(*) INTO old_count FROM public.members;
 IF jsonb_array_length(before_rows)<>3 THEN RAISE EXCEPTION 'Ledger cardinality changed'; END IF;
 BEGIN UPDATE registry_private.v2_csv_manifest_rows SET payload='{}' WHERE manifest_id=mid AND row_number=4; RAISE EXCEPTION 'Manifest mutation allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 PERFORM set_config('request.jwt.claim.sub',e::text,true);
 SET LOCAL ROLE authenticated;
 IF public.registry_get_manifest_v2(mid)->>'status'<>'not_found' THEN RAISE EXCEPTION 'Foreign manifest disclosed'; END IF;
 BEGIN PERFORM public.registry_submit_manifest_chunk_v2(gen_random_uuid(),mid,ARRAY[4]); RAISE EXCEPTION 'Foreign manifest accepted'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RESET ROLE;
 RAISE NOTICE 'PASS MANIFEST: raw RPC blocked, ordinal/size validation, mixed outcomes, immutable payload, owner scope and replay';
 PERFORM set_config('request.jwt.claim.sub',b::text,true);
 BEGIN PERFORM public.registry_request_batch_recovery_v2(gen_random_uuid(),mid,d,why); RAISE EXCEPTION 'Active owner takeover'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 UPDATE registry_private.registration_administrators SET active=false,revoked_at=now() WHERE user_id=a;
 PERFORM set_config('request.jwt.claim.sub',a::text,true);
 BEGIN PERFORM public.registry_submit_manifest_chunk_v2(k,mid,ARRAY[1,2,3]); RAISE EXCEPTION 'Revoked owner replay'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 PERFORM set_config('request.jwt.claim.sub',b::text,true);
 k:=gen_random_uuid(); x:=public.registry_request_batch_recovery_v2(k,mid,d,why);
 rec:=(x->>'recovery_id')::uuid;
 IF x->>'status'<>'pending' OR public.registry_request_batch_recovery_v2(k,mid,d,why)<>x THEN RAISE EXCEPTION 'Recovery request/replay failed'; END IF;
 BEGIN PERFORM public.registry_approve_batch_recovery_v2(gen_random_uuid(),rec,why); RAISE EXCEPTION 'Reviewer self approval'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 PERFORM set_config('request.jwt.claim.sub',d::text,true);
 BEGIN PERFORM public.registry_approve_batch_recovery_v2(gen_random_uuid(),rec,why); RAISE EXCEPTION 'Replacement self approval'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 PERFORM set_config('request.jwt.claim.sub',c::text,true);
 k:=gen_random_uuid(); x:=public.registry_approve_batch_recovery_v2(k,rec,why);
 IF x->>'status'<>'transferred' OR public.registry_approve_batch_recovery_v2(k,rec,why)<>x THEN RAISE EXCEPTION 'Independent recovery failed %',x; END IF;
 IF (SELECT jsonb_agg(to_jsonb(r) ORDER BY row_number) FROM registry_private.v2_import_rows r WHERE batch_id=bid)<>before_rows
 OR (SELECT count(*) FROM public.members)<>old_count THEN RAISE EXCEPTION 'Recovery mutated prior business rows'; END IF;
 IF (SELECT original_owner FROM registry_private.v2_csv_manifests WHERE id=mid)<>a THEN RAISE EXCEPTION 'Historical owner overwritten'; END IF;
 PERFORM set_config('request.jwt.claim.sub',d::text,true);
 x:=public.registry_submit_manifest_chunk_v2(gen_random_uuid(),mid,ARRAY[1,2,3,4]);
 IF x->'summary'->>'status'<>'completed' OR (x->'summary'->>'created')::int<>2 OR (x->'summary'->>'review_required')::int<>1
 OR (x->'summary'->>'rejected')::int<>1 THEN RAISE EXCEPTION 'Resume failed %',x; END IF;
 IF (SELECT count(*) FROM public.members)<>old_count+1 THEN RAISE EXCEPTION 'Resume duplicated prior records'; END IF;
 IF (SELECT count(*) FROM registry_private.v2_batch_recovery_events WHERE recovery_id=rec)<>2 THEN RAISE EXCEPTION 'Missing recovery events'; END IF;
 RAISE NOTICE 'PASS RECOVERY: revoked owner, independent reviewer and supervisor, immutable original ledger, new owner resumes once';
 -- Old owner returns before approval of another recovery: stale, no transfer.
 PERFORM set_config('request.jwt.claim.sub',b::text,true);
 x:=public.registry_request_batch_recovery_v2(gen_random_uuid(),third,d,why); rec:=(x->>'recovery_id')::uuid;
 UPDATE registry_private.registration_administrators SET active=true,revoked_at=NULL WHERE user_id=a;
 PERFORM set_config('request.jwt.claim.sub',c::text,true);
 x:=public.registry_approve_batch_recovery_v2(gen_random_uuid(),rec,why);
 IF x->>'status'<>'stale' THEN RAISE EXCEPTION 'Reactivated owner not stale'; END IF;
 PERFORM set_config('request.jwt.claim.sub',a::text,true);
 IF public.registry_get_manifest_v2(mid)->>'status'<>'not_found' THEN RAISE EXCEPTION 'Former owner still has manifest access'; END IF;
 IF public.registry_get_manifest_v2(third)->>'status'<>'found' THEN RAISE EXCEPTION 'Untransferred manifest lost'; END IF;
 BEGIN PERFORM public.registry_submit_manifest_chunk_v2(gen_random_uuid(),mid,ARRAY[4]); RAISE EXCEPTION 'Former owner mutation'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RAISE NOTICE 'PASS RECOVERY: stale owner reactivation stops transfer, former owner denied after transfer';
END $test$;
