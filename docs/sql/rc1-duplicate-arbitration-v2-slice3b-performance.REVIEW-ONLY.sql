-- REVIEW ONLY. Slice 3B first performance tranche; never install remotely.
-- Exact same matcher and candidate JSON order; only factor repeated evaluation.
BEGIN;
DO $$ BEGIN
 IF current_database()<>'lmr_v2_disposable' OR to_regclass('registry_private.v2_disposable_fixture') IS NULL
 THEN RAISE EXCEPTION 'Disposable fixture required'; END IF;
 IF NOT EXISTS(SELECT 1 FROM registry_private.v2_disposable_fixture WHERE marker='synthetic-rc1-v2')
 OR to_regclass('registry_private.v2_review_evidence') IS NULL
 THEN RAISE EXCEPTION 'Hardened fixture required'; END IF;
END $$;
CREATE OR REPLACE FUNCTION registry_private.v2_candidates(p jsonb) RETURNS jsonb
LANGUAGE sql VOLATILE SET search_path='' AS $$
 WITH first_names AS MATERIALIZED (
  SELECT DISTINCT first_name COLLATE pg_catalog."C" AS name FROM public.members
 ), first_matches AS MATERIALIZED (
  SELECT name FROM first_names WHERE registry_private.v2_names_similar(name,p->>'first_name')
 ), eligible AS MATERIALIZED (
  SELECT m.* FROM public.members m JOIN first_matches f ON m.first_name COLLATE pg_catalog."C"=f.name
 ), last_names AS MATERIALIZED (
  SELECT DISTINCT last_name COLLATE pg_catalog."C" AS name FROM eligible
 ), last_matches AS MATERIALIZED (
  SELECT name FROM last_names WHERE registry_private.v2_names_similar(name,p->>'last_name')
 )
 SELECT coalesce(jsonb_agg(jsonb_build_object('member_id',m.id,'uid',m.uid,
 'first_name',m.first_name,'last_name',m.last_name,'parish',m.parish,'identity_revision',m.identity_revision,
 'match_kind',CASE WHEN registry_private.v2_name_normalize(m.first_name)=registry_private.v2_name_normalize(p->>'first_name')
 AND registry_private.v2_name_normalize(m.last_name)=registry_private.v2_name_normalize(p->>'last_name')
 THEN CASE WHEN registry_private.v2_name_normalize(m.parish)=registry_private.v2_name_normalize(p->>'parish')
 THEN 'exact' ELSE 'cross_parish' END ELSE 'similar' END) ORDER BY m.id),'[]'::jsonb)
 FROM eligible m JOIN last_matches l ON m.last_name COLLATE pg_catalog."C"=l.name
$$;
CREATE OR REPLACE FUNCTION registry_private.v2_case_related(p jsonb,excluded uuid,subject_id uuid) RETURNS uuid[]
LANGUAGE sql VOLATILE SET search_path='' AS $$
 WITH open_cases AS MATERIALIZED (
  SELECT id,target_member_id,incoming_payload->>'first_name' AS first_name,incoming_payload->>'last_name' AS last_name
  FROM registry_private.identity_review_cases WHERE id IS DISTINCT FROM excluded AND status IN ('pending','referred')
 ), distinct_names AS MATERIALIZED (
  SELECT DISTINCT first_name COLLATE pg_catalog."C" AS first_name,last_name COLLATE pg_catalog."C" AS last_name FROM open_cases
 ), matching AS MATERIALIZED (
  SELECT first_name,last_name FROM distinct_names WHERE registry_private.v2_names_similar(first_name,p->>'first_name')
   AND registry_private.v2_names_similar(last_name,p->>'last_name')
 )
 SELECT coalesce(array_agg(c.id ORDER BY c.id),'{}'::uuid[]) FROM open_cases c
 WHERE (subject_id IS NOT NULL AND c.target_member_id=subject_id) OR EXISTS(
  SELECT 1 FROM matching m WHERE c.first_name COLLATE pg_catalog."C"=m.first_name AND c.last_name COLLATE pg_catalog."C"=m.last_name)
$$;
-- v2_related is called from intake/legacy adoption; delegate to equivalent case matcher.
CREATE OR REPLACE FUNCTION registry_private.v2_related(p jsonb,excluded uuid) RETURNS uuid[]
LANGUAGE sql VOLATILE SET search_path='' AS $$
 SELECT registry_private.v2_case_related(p,excluded,NULL::uuid)
$$;
-- All existing function privileges preserved; explicitly fence API roles.
REVOKE ALL ON FUNCTION registry_private.v2_candidates(jsonb),registry_private.v2_case_related(jsonb,uuid,uuid),
 registry_private.v2_related(jsonb,uuid) FROM PUBLIC,anon,authenticated;
COMMIT;
