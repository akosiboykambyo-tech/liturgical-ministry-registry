-- Disposable application-integration bridge. No deployed environment.
BEGIN;
DO $$ BEGIN
 IF current_database()<>'lmr_v2_disposable' OR to_regclass('registry_private.v2_disposable_fixture') IS NULL
 THEN RAISE EXCEPTION 'Disposable fixture required'; END IF;
 IF NOT EXISTS(SELECT 1 FROM registry_private.v2_disposable_fixture WHERE marker='synthetic-rc1-v2')
 OR to_regclass('registry_private.v2_csv_manifests') IS NULL
 THEN RAISE EXCEPTION 'Manifest fixture required'; END IF;
END $$;
ALTER TABLE registry_private.v2_csv_manifests DROP CONSTRAINT v2_csv_manifests_parser_version_check;
ALTER TABLE registry_private.v2_csv_manifests ADD CONSTRAINT v2_csv_manifests_parser_version_check
 CHECK(parser_version IN ('lmr-fixture-csv-v1','lmr-application-csv-v1'));
CREATE FUNCTION registry_private.v2_issue_application_csv_manifest(p_owner uuid,p_file_name text,p_bytes bytea,p_rows jsonb) RETURNS uuid
LANGUAGE plpgsql VOLATILE SET search_path='' SET lock_timeout='3s' AS $$
DECLARE h text; n integer; b uuid; m uuid; existing registry_private.v2_csv_manifests%ROWTYPE; fname text:=btrim(p_file_name);
BEGIN
 IF p_owner IS NULL OR fname IS NULL OR length(fname) NOT BETWEEN 1 AND 240
 OR p_bytes IS NULL OR octet_length(p_bytes) NOT BETWEEN 1 AND 2097152
 OR p_rows IS NULL OR jsonb_typeof(p_rows)<>'array'
 THEN RAISE EXCEPTION 'Invalid manifest input' USING ERRCODE='22023'; END IF;
 n:=jsonb_array_length(p_rows);
 IF n NOT BETWEEN 1 AND 3000 OR EXISTS(SELECT 1 FROM jsonb_array_elements(p_rows) x
 WHERE jsonb_typeof(x)<>'object' OR octet_length(x::text)>16384)
 THEN RAISE EXCEPTION 'Manifest workload limit exceeded' USING ERRCODE='22023'; END IF;
 PERFORM 1 FROM registry_private.registration_administrators WHERE user_id=p_owner AND active AND revoked_at IS NULL FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Active owner required' USING ERRCODE='42501'; END IF;
 PERFORM registry_private.v2_lock();
 h:=encode(sha256(p_bytes),'hex');
 SELECT * INTO existing FROM registry_private.v2_csv_manifests WHERE file_sha256=h;
 IF FOUND THEN
  IF NOT EXISTS(SELECT 1 FROM registry_private.v2_import_owners WHERE batch_id=existing.batch_id AND actor_id=p_owner)
  THEN RAISE EXCEPTION 'Manifest unavailable' USING ERRCODE='42501'; END IF;
  IF existing.parser_version<>'lmr-application-csv-v1' OR existing.file_name<>fname OR existing.row_count<>n OR EXISTS(
   SELECT 1 FROM jsonb_array_elements(p_rows) WITH ORDINALITY e(x,i)
   LEFT JOIN registry_private.v2_csv_manifest_rows r ON r.manifest_id=existing.id AND r.row_number=e.i
   WHERE r.payload IS DISTINCT FROM e.x)
  THEN RAISE EXCEPTION 'Manifest parser or metadata conflict' USING ERRCODE='22023'; END IF;
  RETURN existing.id;
 END IF;
 IF EXISTS(SELECT 1 FROM public.import_batches WHERE file_hash=h)
 THEN RAISE EXCEPTION 'Historical file hash requires supervised reconciliation' USING ERRCODE='22023'; END IF;
 IF (SELECT count(*) FROM registry_private.v2_csv_manifests m JOIN registry_private.v2_import_owners o ON o.batch_id=m.batch_id
 JOIN public.import_batches i ON i.id=m.batch_id WHERE o.actor_id=p_owner AND i.status<>'completed')>=3
 THEN RAISE EXCEPTION 'Active manifest limit reached' USING ERRCODE='22023'; END IF;
 INSERT INTO public.import_batches(file_hash,file_name,row_count,unique_inserted,duplicates_routed,status)
 VALUES(h,fname,n,0,0,'processing') RETURNING id INTO b;
 INSERT INTO registry_private.v2_import_owners(batch_id,actor_id) VALUES(b,p_owner);
 INSERT INTO registry_private.v2_csv_manifests(batch_id,file_sha256,file_name,byte_count,row_count,parser_version,original_owner)
 VALUES(b,h,fname,octet_length(p_bytes),n,'lmr-application-csv-v1',p_owner) RETURNING id INTO m;
 INSERT INTO registry_private.v2_csv_manifest_rows(manifest_id,row_number,payload,payload_digest)
 SELECT m,i::integer,x,registry_private.v2_digest(x) FROM jsonb_array_elements(p_rows) WITH ORDINALITY e(x,i);
 RETURN m;
END $$;
REVOKE ALL ON FUNCTION registry_private.v2_issue_application_csv_manifest(uuid,text,bytea,jsonb) FROM PUBLIC,anon,authenticated,service_role;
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
 m:=registry_private.v2_issue_application_csv_manifest(p_actor,p_file_name,decode(p_bytes_hex,'hex'),p_rows);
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
