-- REVIEW ONLY. No Production or existing TEST execution.
-- This is a read-only launch-directory contract, not a role-grant migration.
BEGIN;
DO $$ BEGIN
 IF current_database()<>'lmr_v2_disposable' OR to_regclass('registry_private.v2_disposable_fixture') IS NULL
 THEN RAISE EXCEPTION 'Disposable fixture required'; END IF;
 IF NOT EXISTS(SELECT 1 FROM registry_private.v2_disposable_fixture WHERE marker='synthetic-rc1-v2')
 OR to_regclass('registry_private.v2_batch_supervisor_grants') IS NULL
 OR to_regclass('public.fs_staff_grants') IS NULL
 THEN RAISE EXCEPTION 'Complete disposable launch fixture required'; END IF;
END $$;
CREATE TABLE registry_private.v2_launch_staff_appointments(
 singleton boolean PRIMARY KEY DEFAULT true CHECK(singleton),
 registry_actor uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
 cowl_actor uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
 curia_actor uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
 authorization_reference text NOT NULL CHECK(length(btrim(authorization_reference)) BETWEEN 12 AND 500),
 recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 CHECK(registry_actor<>curia_actor AND registry_actor<>cowl_actor AND cowl_actor<>curia_actor)
);
ALTER TABLE registry_private.v2_launch_staff_appointments ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON registry_private.v2_launch_staff_appointments FROM PUBLIC,anon,authenticated,service_role;
-- Initial binding is owner-only; no names, emails or guessed UUIDs in source.
-- Fail closed if existing grants differ, rather than silently revoking anyone.
CREATE FUNCTION public.staff_access_launch_roster_v1() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path='' AS $$
DECLARE actor uuid:=auth.uid(); a registry_private.v2_launch_staff_appointments%ROWTYPE; o jsonb;
BEGIN
 SELECT * INTO a FROM registry_private.v2_launch_staff_appointments WHERE singleton;
 IF NOT FOUND OR actor IS NULL OR actor<>a.registry_actor OR NOT EXISTS(
   SELECT 1 FROM registry_private.registration_administrators WHERE user_id=actor AND active AND revoked_at IS NULL)
 THEN RAISE EXCEPTION 'Approved Registry administrator required' USING ERRCODE='42501'; END IF;
 IF (SELECT count(*) FROM auth.users u WHERE u.id IN(a.registry_actor,a.cowl_actor,a.curia_actor) AND u.email IS NOT NULL AND btrim(u.email)<>'' AND u.email_confirmed_at IS NOT NULL AND NOT coalesce(u.is_anonymous,false) AND (u.banned_until IS NULL OR u.banned_until<=now()))<>3
 OR (SELECT count(*) FROM registry_private.registration_administrators WHERE active AND revoked_at IS NULL)<>1
 OR (SELECT count(*) FROM public.fs_staff_grants WHERE revoked_at IS NULL)<>2
 OR NOT EXISTS(SELECT 1 FROM public.fs_staff_grants WHERE user_id=a.cowl_actor AND role_code='cowl_financial_workspace_viewer' AND revoked_at IS NULL AND granted_at<=now() AND (expires_at IS NULL OR expires_at>now()))
 OR NOT EXISTS(SELECT 1 FROM public.fs_staff_grants WHERE user_id=a.curia_actor AND role_code='curia_financial_workspace_viewer' AND revoked_at IS NULL AND granted_at<=now() AND (expires_at IS NULL OR expires_at>now()))
 OR EXISTS(SELECT 1 FROM registry_private.identity_reviewer_grants WHERE active AND revoked_at IS NULL)
 OR EXISTS(SELECT 1 FROM registry_private.v2_evidence_custodian_grants WHERE active AND revoked_at IS NULL)
 OR EXISTS(SELECT 1 FROM registry_private.v2_legacy_supervisor_grants WHERE active AND revoked_at IS NULL)
 OR EXISTS(SELECT 1 FROM registry_private.v2_batch_supervisor_grants WHERE active AND revoked_at IS NULL)
 THEN RAISE EXCEPTION 'Launch appointment and active grant mismatch' USING ERRCODE='42501'; END IF;
 WITH roles AS (
 SELECT actor AS user_id,'registry_administrator'::text AS role_code
 UNION ALL SELECT a.cowl_actor,'cowl_financial_workspace_viewer'
 UNION ALL SELECT a.curia_actor,'curia_financial_workspace_viewer'
 ), roster AS (
 SELECT u.id,u.email,jsonb_agg(jsonb_build_object('roleCode',r.role_code,'active',true) ORDER BY r.role_code) AS roles
 FROM roles r JOIN auth.users u ON u.id=r.user_id GROUP BY u.id,u.email
 )
 SELECT jsonb_build_object('currentUserId',actor,'mutationsEnabled',false,
 'users',coalesce(jsonb_agg(to_jsonb(roster) ORDER BY id),'[]'::jsonb)) INTO o FROM roster;
 RETURN o;
END $$;
REVOKE ALL ON FUNCTION public.staff_access_launch_roster_v1() FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.staff_access_launch_roster_v1() TO authenticated;

-- Explicit initial appointment binding. Owner-only, immutable through API
-- roles, and no account creation, grants, revocations or role inference.
CREATE FUNCTION registry_private.v2_launch_binding_preflight(
 p_registry uuid,p_cowl uuid,p_curia uuid
) RETURNS jsonb LANGUAGE sql STABLE SET search_path='' AS $$
 SELECT jsonb_build_object(
  'distinct_accounts',p_registry IS NOT NULL AND p_cowl IS NOT NULL AND p_curia IS NOT NULL AND p_registry<>p_curia AND p_registry<>p_cowl AND p_cowl<>p_curia,
  'accounts_eligible',(SELECT count(*)=3 FROM auth.users u WHERE u.id IN(p_registry,p_cowl,p_curia)
   AND u.email IS NOT NULL AND btrim(u.email)<>'' AND u.email_confirmed_at IS NOT NULL
   AND NOT coalesce(u.is_anonymous,false) AND (u.banned_until IS NULL OR u.banned_until<=now())),
  'registry_grants_match',(SELECT count(*)=1 FROM registry_private.registration_administrators WHERE active AND revoked_at IS NULL)
   AND EXISTS(SELECT 1 FROM registry_private.registration_administrators WHERE user_id=p_registry AND active AND revoked_at IS NULL),
  'finance_grants_match',(SELECT count(*)=2 FROM public.fs_staff_grants WHERE revoked_at IS NULL)
   AND EXISTS(SELECT 1 FROM public.fs_staff_grants WHERE user_id=p_cowl AND role_code='cowl_financial_workspace_viewer'
     AND revoked_at IS NULL AND granted_at<=now() AND (expires_at IS NULL OR expires_at>now()))
   AND EXISTS(SELECT 1 FROM public.fs_staff_grants WHERE user_id=p_curia AND role_code='curia_financial_workspace_viewer'
     AND revoked_at IS NULL AND granted_at<=now() AND (expires_at IS NULL OR expires_at>now())),
  'independent_roles_unassigned',NOT EXISTS(SELECT 1 FROM registry_private.identity_reviewer_grants WHERE active AND revoked_at IS NULL)
   AND NOT EXISTS(SELECT 1 FROM registry_private.v2_evidence_custodian_grants WHERE active AND revoked_at IS NULL)
   AND NOT EXISTS(SELECT 1 FROM registry_private.v2_legacy_supervisor_grants WHERE active AND revoked_at IS NULL)
   AND NOT EXISTS(SELECT 1 FROM registry_private.v2_batch_supervisor_grants WHERE active AND revoked_at IS NULL),
  'binding_compatible',NOT EXISTS(SELECT 1 FROM registry_private.v2_launch_staff_appointments a
    WHERE a.registry_actor IS DISTINCT FROM p_registry OR a.cowl_actor IS DISTINCT FROM p_cowl OR a.curia_actor IS DISTINCT FROM p_curia)
 );
$$;
CREATE FUNCTION registry_private.v2_bind_launch_staff(
 p_registry uuid,p_cowl uuid,p_curia uuid,p_authorization_reference text
) RETURNS jsonb LANGUAGE plpgsql VOLATILE SET search_path='' SET lock_timeout='3s' AS $$
DECLARE checks jsonb; existing registry_private.v2_launch_staff_appointments%ROWTYPE;
BEGIN
 IF NOT EXISTS(
 SELECT 1 FROM registry_private.v2_disposable_fixture WHERE marker='synthetic-rc1-v2')
 THEN RAISE EXCEPTION 'Disposable fixture required' USING ERRCODE='42501'; END IF;
 IF p_authorization_reference IS NULL OR length(btrim(p_authorization_reference)) NOT BETWEEN 12 AND 500
 THEN RAISE EXCEPTION 'Approved appointment reference required' USING ERRCODE='22023'; END IF;
 LOCK TABLE registry_private.v2_launch_staff_appointments,
 registry_private.registration_administrators,public.fs_staff_grants,
 registry_private.identity_reviewer_grants,registry_private.v2_evidence_custodian_grants,
 registry_private.v2_legacy_supervisor_grants,registry_private.v2_batch_supervisor_grants IN SHARE ROW EXCLUSIVE MODE;
 PERFORM 1 FROM auth.users WHERE id IN(p_registry,p_cowl,p_curia) ORDER BY id FOR SHARE;
 checks:=registry_private.v2_launch_binding_preflight(p_registry,p_cowl,p_curia);
 IF EXISTS(SELECT 1 FROM jsonb_each(checks) x WHERE x.value IS DISTINCT FROM 'true'::jsonb)
 THEN RAISE EXCEPTION 'Approved accounts or grants do not match; stop and review' USING ERRCODE='42501'; END IF;
 SELECT * INTO existing FROM registry_private.v2_launch_staff_appointments WHERE singleton;
 IF FOUND THEN
  IF existing.authorization_reference IS DISTINCT FROM btrim(p_authorization_reference)
  THEN RAISE EXCEPTION 'Existing appointment reference differs; no overwrite' USING ERRCODE='42501'; END IF;
  RETURN jsonb_build_object('status','already_bound');
 END IF;
 INSERT INTO registry_private.v2_launch_staff_appointments(registry_actor,cowl_actor,curia_actor,authorization_reference)
 VALUES(p_registry,p_cowl,p_curia,btrim(p_authorization_reference));
 RETURN jsonb_build_object('status','bound');
END $$;
REVOKE ALL ON FUNCTION registry_private.v2_launch_binding_preflight(uuid,uuid,uuid),
 registry_private.v2_bind_launch_staff(uuid,uuid,uuid,text) FROM PUBLIC,anon,authenticated,service_role;
CREATE TRIGGER v2_launch_appointment_no_rewrite BEFORE UPDATE OR DELETE ON registry_private.v2_launch_staff_appointments
 FOR EACH ROW EXECUTE FUNCTION registry_private.v2_forbid_destructive();
CREATE TRIGGER v2_launch_appointment_no_truncate BEFORE TRUNCATE ON registry_private.v2_launch_staff_appointments
 FOR EACH STATEMENT EXECUTE FUNCTION registry_private.v2_forbid_destructive();

COMMIT;
