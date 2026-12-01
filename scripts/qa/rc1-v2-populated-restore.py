#!/usr/bin/env python3
"""Synthetic populated restore into a separate database in the local CI cluster.
Never connect to remote services. Backup is ephemeral; no artifacts uploaded.
This tests logical DB restore, not a restored GoTrue/Storage service stack.
"""
import os, subprocess, tempfile, pathlib, time, json, re
assert os.environ.get("CI") == "true"
env = {}
for line in pathlib.Path(os.environ["RC1_LOCAL_ENV"]).read_text().splitlines():
    if re.match(r"^[A-Z_]+=", line):
        key, value = line.split("=", 1)
        env[key] = value.strip('"').strip("'")
from urllib.parse import urlparse
db = urlparse(env["DB_URL"])
assert db.hostname in ("127.0.0.1", "localhost") and db.path == "/postgres"
assert re.fullmatch(r"http://(127\.0\.0\.1|localhost):\d+",env["API_URL"])
containers = subprocess.check_output(["docker","ps","--filter","name=supabase_db_","--format","{{.Names}}"],text=True).splitlines()
assert len(containers)==1 and re.fullmatch(r"supabase_db_[A-Za-z0-9_-]+",containers[0])
prefix=["docker","exec","-i","-e","PGPASSWORD=postgres",containers[0]]
def query(database,sql,role="postgres"):
    return subprocess.check_output(prefix+["psql","-X","-At","-v","ON_ERROR_STOP=1","-U",role,"-d",database,"-c",sql],text=True).strip()
assert query("postgres","SELECT marker FROM registry_private.v2_disposable_fixture")=="synthetic-rc1-v2"
restore_role="supabase_admin"
assert query("postgres","SELECT current_user||\u0027:\u0027||rolsuper::text FROM pg_roles WHERE rolname=current_user",restore_role)=="supabase_admin:true", "Disposable platform owner required for exact ownership restoration"
assert query("postgres","SELECT marker FROM registry_private.v2_disposable_fixture",restore_role)=="synthetic-rc1-v2"
target="lmr_gate4_restore"
assert query("postgres","SELECT count(*) FROM pg_database WHERE datname='"+target+"'")=="0"
tables=["public.members","public.member_ministries","public.audit_logs","public.duplicate_flags","public.import_batches","public.fs_staff_grants","public.certificate_downloads","registry_private.registration_administrators","registry_private.identity_review_cases","registry_private.identity_review_events","registry_private.v2_launch_staff_appointments","registry_private.v2_launch_transfer_events","auth.users","auth.identities","storage.buckets","storage.objects"]
def snapshot(database):
    # Digest row contents in a deterministic order. Never print values or hashes.
    result={}
    for table in tables:
        result[table]=query(database,"SELECT count(*)::text || ':' || md5(coalesce(string_agg(md5(to_jsonb(t)::text),',' ORDER BY md5(to_jsonb(t)::text)),'')) FROM "+table+" t")
    result["policies"]=query(database,"SELECT md5(coalesce(string_agg(to_jsonb(p)::text,',' ORDER BY schemaname,tablename,policyname),'')) FROM pg_policies p WHERE schemaname IN ('public','registry_private')")
    result["table_acl"]=query(database,"SELECT md5(coalesce(string_agg(n.nspname||'.'||c.relname||':'||pg_get_userbyid(c.relowner)||':'||coalesce(c.relacl::text,'')||':'||c.relrowsecurity::text||':'||c.relforcerowsecurity::text,',' ORDER BY n.nspname,c.relname),'')) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace WHERE n.nspname IN ('public','registry_private') AND c.relkind IN ('r','p')")
    result["routine_security"]=query(database,"SELECT md5(coalesce(string_agg(n.nspname||'.'||p.oid::regprocedure::text||':'||pg_get_userbyid(p.proowner)||':'||p.prosecdef::text||':'||coalesce(p.proacl::text,'')||':'||coalesce(p.proconfig::text,''),',' ORDER BY n.nspname,p.oid::regprocedure::text),'')) FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname IN ('public','registry_private') AND p.prokind='f'")
    return result
before=snapshot("postgres")
for table in ["public.members","public.member_ministries","public.audit_logs","public.fs_staff_grants","registry_private.identity_review_cases","registry_private.v2_launch_staff_appointments","registry_private.v2_launch_transfer_events","auth.users"]:
    assert int(before[table].split(":")[0])>0,table+" must be populated"
started=time.monotonic()
with tempfile.TemporaryDirectory(prefix="lmr-gate4-") as work:
    archive=pathlib.Path(work)/"synthetic.dump"
    fd=os.open(archive,os.O_CREAT|os.O_EXCL|os.O_WRONLY,0o600)
    with os.fdopen(fd,"wb") as out:
        subprocess.run(prefix+["pg_dump","-U",restore_role,"-d","postgres","--format=custom"],stdout=out,check=True)
    assert archive.stat().st_size>0
    dump_seconds=time.monotonic()-started
    query("postgres","CREATE DATABASE "+target+" TEMPLATE template0",restore_role)
    try:
        restore_start=time.monotonic()
        with archive.open("rb") as inp:
            subprocess.run(prefix+["pg_restore","-U",restore_role,"-d",target,"--exit-on-error","--single-transaction"],stdin=inp,check=True)
        after=snapshot(target)
        assert after==before,"Restored mismatch in: "+",".join(k for k in before if after.get(k)!=before[k])
        assert snapshot("postgres")==before,"source changed during rehearsal"
        print(json.dumps({"status":"PASS GATE 4 POPULATED DATABASE RESTORE","tables_verified":len(tables),"archive_bytes":archive.stat().st_size,"dump_seconds":round(dump_seconds,2),"restore_and_verify_seconds":round(time.monotonic()-restore_start,2),"scope":"synthetic, same-cluster separate database; no live recovery point"}))
    finally:
        query("postgres","DROP DATABASE "+target+" WITH (FORCE)",restore_role)
