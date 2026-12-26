\set ON_ERROR_STOP on
DO $qa$
DECLARE t text; digest text; n integer; review_id uuid; actor uuid:='91000000-0000-0000-0000-000000000001'; former uuid:='91000000-0000-0000-0000-000000000002';
BEGIN
 FOR t IN SELECT name FROM registry_private.qa_dependency_before LOOP
  EXECUTE format('SELECT md5(string_agg(to_jsonb(x)::text,'','' ORDER BY to_jsonb(x)::text)) FROM public.%I x',t) INTO digest;
  IF digest IS DISTINCT FROM (SELECT fingerprint FROM registry_private.qa_dependency_before WHERE name=t) THEN RAISE EXCEPTION 'Existing history changed: %',t; END IF;
 END LOOP;
 PERFORM set_config('request.jwt.claim.sub',former::text,true);
 PERFORM set_config('qa.stale_role','admin',true);
 SET LOCAL ROLE authenticated;
 IF (SELECT count(*) FROM public.certificate_downloads)<>0 OR (SELECT count(*) FROM public.scanned_duplicates)<>0 OR (SELECT count(*) FROM public.renewal_review_items)<>0 THEN RAISE EXCEPTION 'Former holder can read history'; END IF;
 UPDATE public.signatories SET name='Unauthorized';
 GET DIAGNOSTICS n=ROW_COUNT;
 IF n<>0 THEN RAISE EXCEPTION 'Former signatory write'; END IF;
 BEGIN
  INSERT INTO public.renewal_review_items(submission_id,source_filename,source_position,first_name,last_name,parish,ministry,reason,candidates,created_by) VALUES(gen_random_uuid(),'denied.csv',1,'Denied','Fixture','Parish','Mother Butler Guild','unmatched','[]',former);
  RAISE EXCEPTION 'Stale metadata authorized renewal';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RESET ROLE;
 PERFORM set_config('request.jwt.claim.sub',actor::text,true);
 PERFORM set_config('qa.stale_role','',true);
 SET LOCAL ROLE authenticated;
 IF (SELECT count(*) FROM public.certificate_downloads)<>1 OR (SELECT count(*) FROM public.scanned_duplicates)<>1 OR (SELECT count(*) FROM public.renewal_review_items)<>1 THEN RAISE EXCEPTION 'New Registry holder cannot read'; END IF;
 BEGIN
  UPDATE public.certificate_downloads SET download_count=999;
  RAISE EXCEPTION 'Direct certificate counter write allowed';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
  PERFORM public.merge_duplicate_members(gen_random_uuid(),ARRAY[gen_random_uuid()],ARRAY['Mother Butler Guild']);
  RAISE EXCEPTION 'Legacy merge allowed';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 INSERT INTO public.renewal_review_items(submission_id,source_filename,source_position,first_name,last_name,parish,ministry,reason,candidates,created_by) VALUES(gen_random_uuid(),'active.csv',1,'Synthetic','New','Parish','Mother Butler Guild','unmatched','[]',actor) RETURNING public.renewal_review_items.id INTO review_id;
 BEGIN
  UPDATE public.renewal_review_items SET first_name='Rewritten' WHERE public.renewal_review_items.id=review_id;
  RAISE EXCEPTION 'Exception source details rewrite allowed';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 UPDATE public.renewal_review_items SET status='resolved',resolution='no_action_required',resolution_notes='Synthetic administrative review only',resolved_by=actor,resolved_at=now() WHERE public.renewal_review_items.id=review_id;
 GET DIAGNOSTICS n=ROW_COUNT;
 IF n<>1 THEN RAISE EXCEPTION 'Authorized review state transition failed'; END IF;
 UPDATE public.renewal_review_items SET status='dismissed' WHERE public.renewal_review_items.id=review_id;
 GET DIAGNOSTICS n=ROW_COUNT;
 IF n<>0 THEN RAISE EXCEPTION 'Closed review rewritten'; END IF;
 UPDATE public.signatories SET name='Synthetic authorized change';
 GET DIAGNOSTICS n=ROW_COUNT;
 IF n<>1 THEN RAISE EXCEPTION 'Approved signatory maintenance blocked'; END IF;
 RESET ROLE;
 SET LOCAL ROLE anon;
 IF (SELECT count(*) FROM public.system_settings)<>1 OR (SELECT count(*) FROM public.signatories)<>1 THEN RAISE EXCEPTION 'Public compatibility failed'; END IF;
 BEGIN PERFORM count(*) FROM public.public_reports; RAISE EXCEPTION 'Private reports accessible'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN TRUNCATE public.name_correction_requests; RAISE EXCEPTION 'Anonymous truncate allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RESET ROLE;
 SET LOCAL ROLE service_role;
 UPDATE public.certificate_downloads SET download_count=3;
 GET DIAGNOSTICS n=ROW_COUNT;
 IF n<>1 THEN RAISE EXCEPTION 'Server certificate allocation grant missing'; END IF;
 INSERT INTO public.public_reports(status) VALUES('open');
 BEGIN DELETE FROM public.scanned_duplicates; RAISE EXCEPTION 'Service history deletion allowed'; EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RESET ROLE;
 RAISE NOTICE 'PASS DEPENDENT PRIVILEGES: preserved source rows, former token denied, current Registry access, immutable exception source and closed state, server certificate/report access, public key scope, obsolete merge blocked';
END $qa$;
