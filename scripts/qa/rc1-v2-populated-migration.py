#!/usr/bin/env python3
"""Rehearse core legacy-to-v2 DDL with pre-existing synthetic business rows.
Local CI Unix socket only. No Supabase credentials, no remote database.
This does not produce operational migration SQL or full production parity.
"""
import os
import pathlib
import subprocess
import json
import time

if os.environ.get("CI") != "true":
    raise RuntimeError("Dedicated CI fixture required")
root=pathlib.Path(__file__).resolve().parents[2]
os.chdir(root)
base=["sudo","-u","postgres","psql","-X","-qAt","-v","ON_ERROR_STOP=1","-h","/var/run/postgresql","-d","lmr_v2_disposable"]
def sql(text, capture=False):
    r=subprocess.run(base,input=text,text=True,stdout=subprocess.PIPE if capture else None,check=True)
    return r.stdout.strip() if capture else None
def require(condition,message):
    if not condition:
        raise RuntimeError(message)
def scalar(text):
    return sql(text,True)
def runfile(path):
    sql(pathlib.Path(path).read_text())
require(scalar("SELECT current_database()='lmr_v2_disposable' AND inet_server_addr() IS NULL AND to_regclass('public.members') IS NULL;")=="t","Fresh local fixture required")
runfile("tests/qa/rc1-v2-slice1-bootstrap.sql")
# Manifest SQL expects the same explicit API role as the existing SQL CI.
sql("CREATE ROLE service_role NOLOGIN;")
runfile("tests/qa/rc1-live-prodshape-schema.sql")
# Use only the exact previously reviewed RPC bodies, not the Production migration.
import tempfile
with tempfile.TemporaryDirectory(prefix="lmr-populated-") as temp:
    extracted=pathlib.Path(temp)/"legacy.sql"
    subprocess.run(["python3","scripts/qa/rc1-extract-production-rpc.py",str(extracted)],check=True)
    sql(extracted.read_text())
sql("""
CREATE TABLE registry_private.v2_disposable_fixture(marker text PRIMARY KEY);
INSERT INTO registry_private.v2_disposable_fixture VALUES ('synthetic-rc1-v2');
CREATE TABLE registry_private.qa_populated_migration_fixture(marker text PRIMARY KEY CHECK(marker='pre-v2-synthetic-100'));
INSERT INTO registry_private.qa_populated_migration_fixture VALUES ('pre-v2-synthetic-100');
INSERT INTO auth.users(id) VALUES ('80000000-0000-0000-0000-000000000001'),('80000000-0000-0000-0000-000000000002');
INSERT INTO registry_private.registration_administrators(user_id,active) VALUES ('80000000-0000-0000-0000-000000000001',true);
INSERT INTO public.members(id,first_name,last_name,parish,ministries,service_year,notes)
 SELECT gen_random_uuid(),'Legacy'||g,'Fixture'||g,'Synthetic Parish '||(g%5),
 ARRAY['Mother Butler Guild'],2026,'Synthetic pre-v2 record' FROM generate_series(1,100) g;
INSERT INTO public.member_ministries(member_id,ministry,status,start_date,renewal_date,expiration_date,document_url,document_uploaded_at)
 SELECT id,'Mother Butler Guild',
 CASE substring(first_name from 7)::int%4 WHEN 0 THEN 'New' WHEN 1 THEN 'Renewed' WHEN 2 THEN 'Inactive' ELSE 'Pending Verification' END,
 CASE WHEN substring(first_name from 7)::int%4 IN (0,1,2) THEN DATE '2025-01-01' END,
 CASE WHEN substring(first_name from 7)::int%4=1 THEN DATE '2026-01-01' END,
 CASE substring(first_name from 7)::int%4 WHEN 0 THEN DATE '2026-01-01' WHEN 1 THEN DATE '2027-01-01' WHEN 2 THEN DATE '2026-01-01' END,
 CASE WHEN substring(first_name from 7)::int%4 IN (0,1,2) THEN 'synthetic-legacy/'||id::text||'.pdf' END,
 CASE WHEN substring(first_name from 7)::int%4 IN (0,1,2) THEN TIMESTAMPTZ '2026-01-01 00:00:00+00' END
 FROM public.members;
INSERT INTO storage.objects(bucket_id,name) SELECT 'member-documents',document_url FROM public.member_ministries WHERE document_url IS NOT NULL;
SELECT registry_private.registry_sync_member_mirror_v1(id) FROM public.members;
INSERT INTO public.duplicate_flags(id,existing_member_id,incoming_data,resolved)
 SELECT '81000000-0000-0000-0000-000000000001',id,jsonb_build_object('first_name',first_name,'last_name',last_name,'parish',parish,'service_year',2026,'ministries',to_jsonb(ministries)),false FROM public.members WHERE first_name='Legacy1';
INSERT INTO public.duplicate_flags(id,existing_member_id,incoming_data,resolved)
 SELECT '81000000-0000-0000-0000-000000000002',id,'{"legacy":"unstructured"}',false FROM public.members WHERE first_name='Legacy2';
INSERT INTO public.duplicate_flags(id,existing_member_id,incoming_data,resolved)
 SELECT '81000000-0000-0000-0000-000000000003',id,'{"legacy":"historical closed"}',true FROM public.members WHERE first_name='Legacy3';
INSERT INTO public.import_batches(file_hash,file_name,row_count,unique_inserted,duplicates_routed,status,completed_at)
 VALUES (repeat('a',64),'synthetic-historical.csv',100,99,1,'completed',now());
""")
tables=["public.members","public.member_ministries","public.audit_logs","public.duplicate_flags","public.import_batches","registry_private.registration_administrators","auth.users","storage.objects"]
def snapshot():
    out={}
    for table in tables:
        out[table]=scalar("SELECT count(*)::text||':'||md5(coalesce(string_agg(md5((to_jsonb(t)-'identity_revision')::text),',' ORDER BY md5((to_jsonb(t)-'identity_revision')::text)),'')) FROM "+table+" t;")
    return out
before=snapshot()
require(before["public.members"].startswith("100:") and before["public.member_ministries"].startswith("100:") and before["public.duplicate_flags"].startswith("3:"),"Unexpected synthetic seed")
s1=pathlib.Path("docs/sql/rc1-duplicate-arbitration-v2-slice1.REVIEW-ONLY.sql").read_text()
# Deliberately do NOT edit the committed empty-fixture guard. First prove it
# rejects existing rows. Then adapt only that specific condition in memory,
# requiring the dedicated marker, exact fixture counts and synthetic names.
old="OR EXISTS (SELECT 1 FROM public.members)\n    OR EXISTS (SELECT 1 FROM public.duplicate_flags)"
require(s1.count(old)==1,"Slice 1 guard drift")
denied=subprocess.run(base,input=s1,text=True,stdout=subprocess.PIPE,stderr=subprocess.PIPE)
require(denied.returncode!=0 and "Unexpected fixture state; stop" in denied.stderr,"Original populated-fixture denial missing")
require(snapshot()==before,"Failed preflight changed existing rows")
adapted=s1.replace(old,"""OR NOT EXISTS (SELECT 1 FROM registry_private.qa_populated_migration_fixture WHERE marker='pre-v2-synthetic-100')
    OR (SELECT count(*) FROM public.members)<>100
    OR EXISTS (SELECT 1 FROM public.members WHERE first_name !~ '^Legacy[0-9]+$' OR last_name !~ '^Fixture[0-9]+$' OR notes IS DISTINCT FROM 'Synthetic pre-v2 record')
    OR (SELECT count(*) FROM public.duplicate_flags)<>3""",1)
require(adapted.rstrip().endswith("COMMIT;"),"Unexpected Slice 1 transaction boundary")
# Inject rollback after all Slice 1 DDL executes, before committing. Verify
# prior indexes and source data survive; no v2 objects can remain.
sql(adapted.rstrip()[:-len("COMMIT;")]+"ROLLBACK;")
require(snapshot()==before,"Rollback changed legacy records")
require(scalar("SELECT to_regclass('public.unique_member_registry_idx') IS NOT NULL AND to_regclass('public.uq_members_name_parish_ministries') IS NOT NULL AND to_regclass('registry_private.identity_review_cases') IS NULL AND to_regprocedure('public.registry_submit_registration_v2(uuid,jsonb)') IS NULL;")=="t","Rollback did not restore original schema")
print("PASS PRE-V2 ROLLBACK: original guard rejected populated input; intentional DDL rollback restored indexes and all legacy rows",flush=True)
start=time.monotonic()
sql(adapted)
for suffix in ["slice2","slice3a","slice3a-legacy-supervision","slice3b-performance","slice3b-manifest"]:
    runfile("docs/sql/rc1-duplicate-arbitration-v2-"+suffix+".REVIEW-ONLY.sql")
require(snapshot()==before,"Migration changed existing business/history records")
require(scalar("SELECT count(*)=100 AND count(DISTINCT uid)=100 AND bool_and(identity_revision=1) FROM public.members;")=="t","Identity preservation failed")
require(scalar("SELECT to_regclass('public.unique_member_registry_idx') IS NULL AND to_regclass('public.uq_members_name_parish_ministries') IS NULL AND to_regclass('public.v2_members_exact_names_idx') IS NOT NULL;")=="t","Index transition failed")
print("PASS PRE-V2 POPULATED DDL: legacy records/UIDs/assignments/audit/flags/import history/private object references unchanged; elapsed_s="+str(round(time.monotonic()-start,3)),flush=True)
# All exercises run with one Registry account and no independent grants. The
# legacy flag remains untouched; new submissions route to review.
sql("""
DO $qa$
DECLARE p jsonb; q jsonb; o jsonb; mid uuid; cid uuid;
BEGIN
 SELECT id,jsonb_build_object('first_name',first_name,'last_name',last_name,'parish',parish,'service_year',service_year,'ministries',to_jsonb(ministries))
 INTO mid,p FROM public.members WHERE first_name='Legacy1';
 PERFORM set_config('request.jwt.claim.sub','80000000-0000-0000-0000-000000000001',true);
 SET LOCAL ROLE authenticated;
 o:=public.registry_submit_registration_v2(gen_random_uuid(),p);
 IF o->>'status' IS DISTINCT FROM 'review_required' THEN RAISE EXCEPTION 'Existing exact member did not route to review'; END IF;
 cid:=(o->>'case_id')::uuid;
 BEGIN
   PERFORM public.registry_admin_member_write_v1('create',p);
   RAISE EXCEPTION 'Legacy intake unexpectedly succeeded';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 BEGIN
   PERFORM public.registry_resolve_identity_review_v2(gen_random_uuid(),cid,1,'hold',NULL,'Synthetic hold without independent grant');
   RAISE EXCEPTION 'Unappointed reviewer unexpectedly succeeded';
 EXCEPTION WHEN insufficient_privilege THEN NULL; END;
 RESET ROLE;
 IF NOT EXISTS(SELECT 1 FROM registry_private.identity_review_candidates WHERE case_id=cid AND member_id=mid) THEN
   RAISE EXCEPTION 'Original member missing from candidate snapshot';
 END IF;
END
$qa$;
""")
require(snapshot()==before,"Review-only intake changed pre-existing business records")
require(scalar("SELECT count(*)=0 FROM registry_private.identity_write_permits;")=="t","Residual identity write permit")
print(json.dumps({"status":"PASS POPULATED CORE MIGRATION REHEARSAL","legacy_members":100,"legacy_assignments":100,"legacy_flags":3,"source_tables_verified":len(tables),"scope":"synthetic SQL-role simulation; subset schema; no operational migration or independent approval"}),flush=True)
