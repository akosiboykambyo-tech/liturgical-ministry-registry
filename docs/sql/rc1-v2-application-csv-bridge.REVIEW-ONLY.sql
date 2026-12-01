-- Disposable application-integration bridge. No deployed environment.
BEGIN;
DO $$ BEGIN
 IF current_database()<>'lmr_v2_disposable' OR to_regclass('registry_private.v2_disposable_fixture') IS NULL
 THEN RAISE EXCEPTION 'Disposable fixture required'; END IF;
 IF NOT EXISTS(SELECT 1 FROM registry_private.v2_disposable_fixture WHERE marker='synthetic-rc1-v2')
 OR to_regclass('registry_private.v2_csv_manifests') IS NULL
 THEN RAISE EXCEPTION 'Manifest fixture required'; END IF;
END $$;
-- Only the trusted application server is allowed to supply parsed rows.
-- Its authenticated user identity is verified through GoTrue before calling.
-- The private issuer independently locks and checks the active Registry grant.
CREATE FUNCTION public.registry_issue_application_csv_manifest_v2(
 p_actor uuid,p_file_name text,p_bytes_hex text,p_rows jsonb
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path='' SET lock_timeout='3s' AS $$
DECLARE m uuid; result jsonb;
BEGIN
 IF p_bytes_hex IS NULL OR length(p_bytes_hex) NOT BETWEEN 2 AND 4194304
 OR length(p_bytes_hex)%2<>0 OR p_bytes_hex !~ '^[0-9a-f]+$'
 THEN RAISE EXCEPTION 'Invalid CSV bytes' USING ERRCODE='22023'; END IF;
 m:=registry_private.v2_issue_fixture_csv_manifest(p_actor,p_file_name,decode(p_bytes_hex,'hex'),p_rows);
 SELECT jsonb_build_object('status','found','manifest_id',id,'row_count',row_count,'file_name',file_name)
 INTO result FROM registry_private.v2_csv_manifests WHERE id=m;
 RETURN result;
END $$;
CREATE FUNCTION public.registry_list_owned_manifests_v2() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER VOLATILE SET search_path='' AS $$
DECLARE a uuid; result jsonb;
BEGIN
 a:=registry_private.v2_actor();
 SELECT coalesce(jsonb_agg(to_jsonb(q) ORDER BY q.created_at DESC,q.manifest_id),'[]'::jsonb) INTO result
 FROM (SELECT m.id AS manifest_id,m.file_name,m.row_count,m.created_at,
 registry_private.v2_batch_summary(m.batch_id) AS summary
 FROM registry_private.v2_csv_manifests m JOIN registry_private.v2_import_owners o ON o.batch_id=m.batch_id
 WHERE o.actor_id=a ORDER BY m.created_at DESC,m.id LIMIT 100) q;
 RETURN result;
END $$;
REVOKE ALL ON FUNCTION public.registry_issue_application_csv_manifest_v2(uuid,text,text,jsonb),
 public.registry_list_owned_manifests_v2() FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.registry_issue_application_csv_manifest_v2(uuid,text,text,jsonb) TO service_role;
GRANT EXECUTE ON FUNCTION public.registry_list_owned_manifests_v2() TO authenticated;
COMMIT;
