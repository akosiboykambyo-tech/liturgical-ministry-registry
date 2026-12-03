-- Disposable application-integration read contracts. Existing write
-- functions remain authoritative. No operational capability provisioning.
BEGIN;
DO $$ BEGIN
 IF current_database()<>'lmr_v2_disposable' OR to_regclass('registry_private.v2_disposable_fixture') IS NULL
 THEN RAISE EXCEPTION 'Disposable fixture required'; END IF;
 IF NOT EXISTS(SELECT 1 FROM registry_private.v2_disposable_fixture WHERE marker='synthetic-rc1-v2')
 OR to_regclass('registry_private.v2_batch_recovery') IS NULL
 OR to_regclass('registry_private.v2_legacy_escalations') IS NULL
 THEN RAISE EXCEPTION 'Exception fixtures required'; END IF;
END $$;
CREATE FUNCTION public.registry_get_review_capabilities_v2() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path='' AS $$
DECLARE a uuid; reviewer boolean;
BEGIN
 a:=registry_private.v2_actor();
 reviewer:=registry_private.v2_can_review(a);
 RETURN jsonb_build_object('reviewer',reviewer,
 'legacy_supervisor',reviewer AND EXISTS(SELECT 1 FROM registry_private.v2_legacy_supervisor_grants WHERE user_id=a AND active AND revoked_at IS NULL),
 'batch_supervisor',reviewer AND EXISTS(SELECT 1 FROM registry_private.v2_batch_supervisor_grants WHERE user_id=a AND active AND revoked_at IS NULL));
END $$;
CREATE FUNCTION public.registry_list_legacy_escalations_v2(p_after uuid DEFAULT NULL,p_limit integer DEFAULT 50) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path='' AS $$
DECLARE a uuid; v_is_supervisor boolean; o jsonb;
BEGIN
 a:=registry_private.v2_actor(true);
 IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'Invalid page size' USING ERRCODE='22023'; END IF;
 v_is_supervisor:=EXISTS(SELECT 1 FROM registry_private.v2_legacy_supervisor_grants WHERE user_id=a AND active AND revoked_at IS NULL);
 SELECT coalesce(jsonb_agg(to_jsonb(q) ORDER BY q.escalation_id),'[]'::jsonb) INTO o FROM (
 SELECT e.id AS escalation_id,e.case_id,e.case_version,e.provenance,e.status,e.reason,e.opened_at,
 (v_is_supervisor AND a<>e.reviewer_id AND a<>c.submitted_by AND e.status='awaiting_supervisor') AS can_supervise
 FROM registry_private.v2_legacy_escalations e JOIN registry_private.identity_review_cases c ON c.id=e.case_id
 WHERE (e.reviewer_id=a OR (v_is_supervisor AND a<>c.submitted_by)) AND (p_after IS NULL OR e.id>p_after)
 ORDER BY e.id LIMIT p_limit) q;
 RETURN o;
END $$;
CREATE FUNCTION public.registry_list_recoverable_manifests_v2(p_after uuid DEFAULT NULL,p_limit integer DEFAULT 50) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path='' AS $$
DECLARE a uuid; o jsonb;
BEGIN
 a:=registry_private.v2_actor(true);
 IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'Invalid page size' USING ERRCODE='22023'; END IF;
 -- No file names, source-row payload, personal identifiers or documents.
 SELECT coalesce(jsonb_agg(to_jsonb(q) ORDER BY q.manifest_id),'[]'::jsonb) INTO o FROM (
 SELECT m.id AS manifest_id,m.row_count,registry_private.v2_batch_summary(m.batch_id) AS summary
 FROM registry_private.v2_csv_manifests m JOIN registry_private.v2_import_owners own ON own.batch_id=m.batch_id
 JOIN public.import_batches i ON i.id=m.batch_id
 WHERE i.status='processing' AND own.actor_id<>a AND (p_after IS NULL OR m.id>p_after)
 AND NOT EXISTS(SELECT 1 FROM registry_private.registration_administrators g WHERE g.user_id=own.actor_id AND g.active AND g.revoked_at IS NULL)
 AND NOT EXISTS(SELECT 1 FROM registry_private.v2_batch_recovery r WHERE r.manifest_id=m.id AND r.status='pending')
 ORDER BY m.id LIMIT p_limit) q;
 RETURN o;
END $$;
CREATE FUNCTION public.registry_list_batch_recoveries_v2(p_after uuid DEFAULT NULL,p_limit integer DEFAULT 50) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path='' AS $$
DECLARE a uuid; v_is_supervisor boolean; o jsonb;
BEGIN
 a:=registry_private.v2_actor(true);
 IF p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100 THEN RAISE EXCEPTION 'Invalid page size' USING ERRCODE='22023'; END IF;
 v_is_supervisor:=EXISTS(SELECT 1 FROM registry_private.v2_batch_supervisor_grants WHERE user_id=a AND active AND revoked_at IS NULL);
 SELECT coalesce(jsonb_agg(to_jsonb(q) ORDER BY q.recovery_id),'[]'::jsonb) INTO o FROM (
 SELECT r.id AS recovery_id,r.manifest_id,r.status,r.reason,r.created_at,r.old_owner,r.new_owner,r.requester,
 (v_is_supervisor AND a NOT IN(r.old_owner,r.new_owner,r.requester) AND r.status='pending') AS can_approve
 FROM registry_private.v2_batch_recovery r
 WHERE (r.requester=a OR (v_is_supervisor AND a NOT IN(r.old_owner,r.new_owner)))
 AND (p_after IS NULL OR r.id>p_after)
 ORDER BY r.id LIMIT p_limit) q;
 RETURN o;
END $$;
REVOKE ALL ON FUNCTION public.registry_get_review_capabilities_v2(),
 public.registry_list_legacy_escalations_v2(uuid,integer),public.registry_list_recoverable_manifests_v2(uuid,integer),
 public.registry_list_batch_recoveries_v2(uuid,integer) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.registry_get_review_capabilities_v2(),
 public.registry_list_legacy_escalations_v2(uuid,integer),public.registry_list_recoverable_manifests_v2(uuid,integer),
 public.registry_list_batch_recoveries_v2(uuid,integer) TO authenticated;
COMMIT;
