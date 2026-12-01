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
 curia_actor uuid NOT NULL REFERENCES auth.users(id) ON DELETE RESTRICT,
 authorization_reference text NOT NULL CHECK(length(btrim(authorization_reference)) BETWEEN 12 AND 500),
 recorded_at timestamptz NOT NULL DEFAULT clock_timestamp(),
 CHECK(registry_actor<>curia_actor)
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
 IF (SELECT count(*) FROM registry_private.registration_administrators WHERE active AND revoked_at IS NULL)<>1
 OR (SELECT count(*) FROM public.fs_staff_grants WHERE revoked_at IS NULL AND granted_at<=now() AND (expires_at IS NULL OR expires_at>now()))<>2
 OR NOT EXISTS(SELECT 1 FROM public.fs_staff_grants WHERE user_id=a.registry_actor AND role_code='cowl_financial_workspace_viewer' AND revoked_at IS NULL AND granted_at<=now() AND (expires_at IS NULL OR expires_at>now()))
 OR NOT EXISTS(SELECT 1 FROM public.fs_staff_grants WHERE user_id=a.curia_actor AND role_code='curia_financial_workspace_viewer' AND revoked_at IS NULL AND granted_at<=now() AND (expires_at IS NULL OR expires_at>now()))
 OR EXISTS(SELECT 1 FROM registry_private.identity_reviewer_grants WHERE active AND revoked_at IS NULL)
 OR EXISTS(SELECT 1 FROM registry_private.v2_evidence_custodian_grants WHERE active AND revoked_at IS NULL)
 OR EXISTS(SELECT 1 FROM registry_private.v2_legacy_supervisor_grants WHERE active AND revoked_at IS NULL)
 OR EXISTS(SELECT 1 FROM registry_private.v2_batch_supervisor_grants WHERE active AND revoked_at IS NULL)
 THEN RAISE EXCEPTION 'Launch appointment and active grant mismatch' USING ERRCODE='42501'; END IF;
 WITH roles AS (
 SELECT actor AS user_id,'registry_administrator'::text AS role_code
 UNION ALL SELECT a.registry_actor,'cowl_financial_workspace_viewer'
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
COMMIT;
