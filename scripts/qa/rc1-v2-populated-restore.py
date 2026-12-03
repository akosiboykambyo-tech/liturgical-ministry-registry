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
# MAINTAIN was introduced in PostgreSQL 17. This rehearsal is pinned to
# the same major version as Production; do not silently omit a privilege.
server_version_num=int(query("postgres","SHOW server_version_num",restore_role))
if not 170000 <= server_version_num < 180000:
    raise RuntimeError(f"PostgreSQL 17 required for this recovery rehearsal; found {server_version_num}")
print(f"Recovery preflight: PostgreSQL server_version_num={server_version_num}",flush=True)
target="lmr_gate4_restore"
assert query("postgres","SELECT count(*) FROM pg_database WHERE datname='"+target+"'")=="0"
tables=["public.members","public.member_ministries","public.audit_logs","public.duplicate_flags","public.import_batches","public.fs_staff_grants","public.certificate_downloads","public.recommendation_renewal_batches","public.recommendation_renewal_memberships","public.public_reports","public.name_correction_requests","public.system_settings","public.signatories","public.scanned_duplicates","public.renewal_review_items","registry_private.registration_administrators","registry_private.identity_review_cases","registry_private.identity_review_events","registry_private.v2_launch_staff_appointments","registry_private.v2_launch_transfer_events","auth.users","auth.identities","storage.buckets","storage.objects"]
def canonical_policies(rows):
    # TO-role order does not change a PostgreSQL policy's authorization.
    # Preserve every other catalog field verbatim, including both expressions,
    # command and permissive/restrictive mode. Never discard a role or policy.
    policies={}
    for row in rows:
        key=json.dumps([row["schemaname"],row["tablename"],row["policyname"]],separators=(",",":"))
        assert key not in policies,"Duplicate policy catalog identity"
        policies[key]={**row,"roles":sorted(row["roles"])}
    return policies

# Guard against a comparison that accidentally accepts changed authorization.
_policy={"schemaname":"public","tablename":"synthetic","policyname":"qa_policy","roles":["authenticated","anon"],"cmd":"SELECT","permissive":"PERMISSIVE","qual":"true","with_check":None}
assert canonical_policies([_policy])==canonical_policies([{**_policy,"roles":["anon","authenticated"]}])
for _change in [{"roles":["authenticated"]},{"roles":["authenticated","anon","service_role"]},{"qual":"false"},{"with_check":"true"},{"cmd":"ALL"},{"permissive":"RESTRICTIVE"},{"policyname":"different"}]:
    assert canonical_policies([_policy])!=canonical_policies([{**_policy,**_change}]),"Authorization change must fail comparison"
assert canonical_policies([_policy])!=canonical_policies([]),"Missing policy must fail comparison"

def read_policies(database):
    rows=json.loads(query(database,"SELECT coalesce(jsonb_agg(to_jsonb(p) ORDER BY schemaname,tablename,policyname),'[]'::jsonb) FROM pg_policies p WHERE schemaname IN ('public','registry_private','auth','storage')",restore_role))
    return rows,canonical_policies(rows)

# Probe real RLS with local SQL role/claim context. This does not claim a
# restored GoTrue server or a fresh signed session in the restored database.
# The preceding signed API/browser checks exercise genuine tokens on source.
def settings_access_matrix(database):
    expected_public=["public_maintenance","public_marquee"]
    expected_admin=["certificate_template_qa","private_qa_only",*expected_public]
    assert query(database,"SELECT count(*) FROM public.system_settings",restore_role)=="4","Unexpected settings fixture inventory"
    def literal(value):
        return "'"+value.replace("'","''")+"'"
    def probe(role,claims):
        assert role in ("anon","authenticated")
        payload=json.dumps(claims,separators=(",",":"))
        statements=("BEGIN; SET LOCAL ROLE "+role+"; SET LOCAL row_security=on;"
                    +" SET LOCAL request.jwt.claims="+literal(payload)+";"
                    +" SET LOCAL request.jwt.claim.sub="+literal(claims.get("sub",""))+";"
                    +" SET LOCAL request.jwt.claim.role="+literal(role)+";"
                    +" SELECT jsonb_build_object('role',current_user,'rls',row_security_active('public.system_settings'::regclass),'keys',coalesce(jsonb_agg(key ORDER BY key),'[]'::jsonb)) FROM public.system_settings; ROLLBACK;")
        raw=subprocess.check_output(prefix+["psql","-X","-qAt","-v","ON_ERROR_STOP=1","-U",restore_role,"-d",database,"-c",statements],text=True).strip()
        result=json.loads(raw)
        assert result["role"]==role and result["rls"] is True,"RLS probe must not run with owner/bypass privileges"
        return result["keys"]
    matrix={"anonymous":probe("anon",{"role":"anon"})}
    assert matrix["anonymous"]==expected_public,"Anonymous visibility differs from the public allowlist"
    for actor in ["registry","ordinary","cowl","curia","former-registry","former-cowl","former-curia"]:
        email="v2-launch-"+actor+"@local.invalid"
        uid=query(database,"SELECT id::text FROM auth.users WHERE email="+literal(email),restore_role)
        assert re.fullmatch(r"[0-9a-f-]{36}",uid),"Expected one synthetic staff identity"
        matrix[actor]=probe("authenticated",{"role":"authenticated","sub":uid,"email":email})
        assert matrix[actor]==(expected_admin if actor=="registry" else expected_public),"Unexpected settings visibility: "+actor
    return matrix

def snapshot(database):
    # Digest row contents in a deterministic order. Never print values or hashes.
    result={}
    for table in tables:
        result[table]=query(database,"SELECT count(*)::text || ':' || md5(coalesce(string_agg(md5(to_jsonb(t)::text),',' ORDER BY md5(to_jsonb(t)::text)),'')) FROM "+table+" t")
    _,result["policies"]=read_policies(database)
    # ACL arrays are unordered; NULL means the built-in default. Expand every
    # ACL into sorted grants (including grantor and grant option), retaining
    # ownership, RLS flags, column grants, defaults and effective API rights.
    # Compare per-object catalog values; a real extra/missing grant still fails.
    table_security_sql = """
    SELECT coalesce(jsonb_object_agg(n.nspname||'.'||c.relname,
      jsonb_build_object('owner',pg_get_userbyid(c.relowner),'rls',c.relrowsecurity,'force_rls',c.relforcerowsecurity,
        'acl',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.grantor,x.grantee,x.privilege_type,x.is_grantable)
          FROM aclexplode(CASE WHEN cardinality(coalesce(c.relacl,acldefault('r',c.relowner)))=0 THEN NULL::aclitem[] ELSE coalesce(c.relacl,acldefault('r',c.relowner)) END) x),'[]'::jsonb),
        'columns',coalesce((SELECT jsonb_object_agg(a.attname,
          coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.grantor,x.grantee,x.privilege_type,x.is_grantable)
           FROM aclexplode(CASE WHEN cardinality(a.attacl)=0 THEN NULL::aclitem[] ELSE a.attacl END) x),'[]'::jsonb))
          FROM pg_attribute a WHERE a.attrelid=c.oid AND a.attnum>0 AND NOT a.attisdropped),'{}'::jsonb),
        'api_rights', (SELECT jsonb_object_agg(r.rolname,(SELECT jsonb_object_agg(p.privilege,has_table_privilege(r.oid,c.oid,p.privilege))
          FROM unnest(ARRAY['SELECT','INSERT','UPDATE','DELETE','TRUNCATE','REFERENCES','TRIGGER','MAINTAIN']) p(privilege)))
          FROM pg_roles r WHERE r.rolname IN ('anon','authenticated','service_role'))
      )),'{}'::jsonb)
    FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace
    WHERE n.nspname IN ('public','registry_private','auth','storage') AND c.relkind IN ('r','p')
    """
    result["table_acl"]=json.loads(query(database,table_security_sql,restore_role))
    routine_security_sql = """
    SELECT coalesce(jsonb_object_agg(n.nspname||'.'||p.oid::regprocedure::text,
      jsonb_build_object('owner',pg_get_userbyid(p.proowner),'definer',p.prosecdef,
      'acl',coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.grantor,x.grantee,x.privilege_type,x.is_grantable)
      FROM aclexplode(CASE WHEN cardinality(coalesce(p.proacl,acldefault('f',p.proowner)))=0 THEN NULL::aclitem[] ELSE coalesce(p.proacl,acldefault('f',p.proowner)) END) x),'[]'::jsonb),
      'config',coalesce(to_jsonb(p.proconfig),'[]'::jsonb),'definition_digest',md5(pg_get_functiondef(p.oid)),
      'api_rights',(SELECT jsonb_object_agg(r.rolname,has_function_privilege(r.oid,p.oid,'EXECUTE'))
      FROM pg_roles r WHERE r.rolname IN ('anon','authenticated','service_role')))),'{}'::jsonb)
    FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace
    WHERE n.nspname IN ('public','registry_private') AND p.prokind='f'
    """
    result["routine_security"]=json.loads(query(database,routine_security_sql,restore_role))
    default_acl_sql = """
    SELECT coalesce(jsonb_object_agg(pg_get_userbyid(d.defaclrole)::text||':'||coalesce(n.nspname::text,'GLOBAL')||':'||d.defaclobjtype::text,
    coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.grantor,x.grantee,x.privilege_type,x.is_grantable)
     FROM aclexplode(CASE WHEN cardinality(d.defaclacl)=0 THEN NULL::aclitem[] ELSE d.defaclacl END) x),'[]'::jsonb)),'{}'::jsonb)
    FROM pg_default_acl d LEFT JOIN pg_namespace n ON n.oid=d.defaclnamespace
    WHERE d.defaclnamespace=0 OR n.nspname IN ('public','registry_private','auth','storage')
    """
    result["default_acl"]=json.loads(query(database,default_acl_sql,restore_role))
    return result
# Supabase's GraphQL wrapper is provisioned by platform bootstrap and can be
# absent in a template0 restore even though its ACL is present in pg_dump.
# Capture its exact definition, owner and extension membership from the
# disposable source; restore the ACL, never suppress or discard it.
graphql_signature="graphql_public.graphql(text,text,jsonb,jsonb)"
graphql_meta_sql="SELECT jsonb_build_object('definition',pg_get_functiondef(p.oid),'owner',pg_get_userbyid(p.proowner),'acl',p.proacl::text,'extension',(SELECT e.extname FROM pg_depend d JOIN pg_extension e ON e.oid=d.refobjid WHERE d.classid='pg_proc'::regclass AND d.objid=p.oid AND d.refclassid='pg_extension'::regclass AND d.deptype='e')) FROM pg_proc p WHERE p.oid=to_regprocedure('"+graphql_signature+"')"
graphql_source=json.loads(query("postgres",graphql_meta_sql,restore_role))
assert graphql_source["definition"] and graphql_source["owner"]
# Exercise the exact empty/NULL ACL edge case before the restore.
assert query("postgres", "SELECT count(*) FROM aclexplode(CASE WHEN cardinality('{}'::aclitem[])=0 THEN NULL::aclitem[] ELSE '{}'::aclitem[] END)",restore_role)=="0"
assert query("postgres", "SELECT count(*) FROM aclexplode(NULL::aclitem[])",restore_role)=="0"
assert query("postgres", "SELECT count(*)>0 FROM aclexplode(acldefault('r',(SELECT oid FROM pg_roles WHERE rolname=current_user)))",restore_role)=="t"
# Verify the catalog key expression against the actual PostgreSQL types.
assert query("postgres", "SELECT count(*)>=0 FROM (SELECT pg_get_userbyid(d.defaclrole)::text||':'||coalesce(n.nspname::text,'GLOBAL')||':'||d.defaclobjtype::text AS acl_key FROM pg_default_acl d LEFT JOIN pg_namespace n ON n.oid=d.defaclnamespace) keys",restore_role)=="t"
assert query("postgres", "SELECT has_table_privilege('postgres','public.members','MAINTAIN') IS NOT NULL",restore_role)=="t"
source_policy_rows,_=read_policies("postgres")
source_settings_access=settings_access_matrix("postgres")
before=snapshot("postgres")
for table in ["public.members","public.member_ministries","public.audit_logs","public.fs_staff_grants","registry_private.identity_review_cases","registry_private.v2_launch_staff_appointments","registry_private.v2_launch_transfer_events","auth.users"]:
    assert int(before[table].split(":")[0])>0,table+" must be populated"
for table in ["public.certificate_downloads","public.recommendation_renewal_batches","public.recommendation_renewal_memberships","public.public_reports","public.name_correction_requests","public.system_settings","public.signatories","storage.objects"]:
    assert int(before[table].split(":")[0])>0,table+" must be populated by the expanded signed rehearsal"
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
        # Defer ONLY the known GraphQL-wrapper ACL entry. Restore everything
        # else with ownership and ACLs intact. Then reconstruct that wrapper
        # if absent and replay the original ACL entry. Unknown errors fail.
        with archive.open("rb") as inp:
            toc=subprocess.check_output(prefix+["pg_restore","--list"],stdin=inp,text=True)
        entries=toc.splitlines()
        deferred=[line for line in entries if re.match(r"^\d+;\s+\d+\s+\d+\s+ACL\s+graphql_public\s+FUNCTION\s+graphql\(",line)]
        assert len(deferred)==1,"Unexpected GraphQL archive inventory; review rather than skip ACLs"
        main_list=pathlib.Path(work)/"main.list"
        acl_list=pathlib.Path(work)/"graphql-acl.list"
        main_list.write_text("\n".join(line for line in entries if line not in deferred)+"\n")
        acl_list.write_text(deferred[0]+"\n")
        # Fixed paths inside verified throwaway DB container, no host mounts.
        main_remote="/tmp/lmr-gate4-main.list"
        acl_remote="/tmp/lmr-gate4-graphql-acl.list"
        for local,remote in [(main_list,main_remote),(acl_list,acl_remote)]:
            subprocess.run(["docker","cp",str(local),containers[0]+":"+remote],check=True)
        try:
            with archive.open("rb") as inp:
                subprocess.run(prefix+["pg_restore","-U",restore_role,"-d",target,"--exit-on-error","--single-transaction","--use-list="+main_remote],stdin=inp,check=True)
            if query(target,"SELECT to_regprocedure('"+graphql_signature+"') IS NULL",restore_role)=="t":
                # The source definition is catalog-derived local fixture SQL,
                # not a substitute stub or an externally provided command.
                query(target,graphql_source["definition"],restore_role)
                def ident(x):
                    return '"'+x.replace('"','""')+'"'
                query(target,"ALTER FUNCTION "+graphql_signature+" OWNER TO "+ident(graphql_source["owner"]),restore_role)
                if graphql_source["extension"]:
                    query(target,"ALTER EXTENSION "+ident(graphql_source["extension"])+" ADD FUNCTION "+graphql_signature,restore_role)
            with archive.open("rb") as inp:
                subprocess.run(prefix+["pg_restore","-U",restore_role,"-d",target,"--exit-on-error","--single-transaction","--use-list="+acl_remote],stdin=inp,check=True)
            assert json.loads(query(target,graphql_meta_sql,restore_role))==graphql_source,"GraphQL wrapper definition/ownership/ACL/extension differs"
        finally:
            subprocess.run(prefix+["rm","-f",main_remote,acl_remote],check=True)
        restored_policy_rows,_=read_policies(target)
        after=snapshot(target)
        assert settings_access_matrix(target)==source_settings_access,"Restored public/private settings visibility differs"
        print("PASS RESTORE SETTINGS ACCESS: anonymous, active Registry, ordinary, Finance and former staff match explicit expected allowlists on both databases",flush=True)
        # Safe to show ONLY the known synthetic fixture expression on mismatch.
        policy_key=json.dumps(["public","system_settings","rc1_prod_public_site_settings_select"],separators=(",",":"))
        source_policy=before["policies"].get(policy_key)
        restored_policy=after["policies"].get(policy_key)
        if source_policy!=restored_policy:
            print("RESTORE SETTINGS POLICY SOURCE QUAL:",source_policy.get("qual") if source_policy else "<missing>",flush=True)
            print("RESTORE SETTINGS POLICY DESTINATION QUAL:",restored_policy.get("qual") if restored_policy else "<missing>",flush=True)
        if before["policies"]==after["policies"] and source_policy_rows!=restored_policy_rows:
            print("RESTORE POLICY REPRESENTATION: TO-role ordering differs; all policy identities, role memberships and other fields match",flush=True)
        if after!=before:
            for k in before:
                if after.get(k)==before[k]: continue
                if isinstance(before[k],dict) and isinstance(after.get(k),dict):
                    changed=sorted(set(before[k])|set(after[k]))
                    for obj in changed:
                        if before[k].get(obj)!=after[k].get(obj):
                            # Only synthetic catalog object names and changed
                            # field labels, no row values, grants or credentials.
                            x,y=before[k].get(obj),after[k].get(obj)
                            fields=sorted(set(x)|set(y)) if isinstance(x,dict) and isinstance(y,dict) else []
                            print("RESTORE CATALOG DIFFERENCE:",k,obj,
                                  ",".join(z for z in fields if x.get(z)!=y.get(z)) if fields else "value differs",flush=True)
                else: print("RESTORE FINGERPRINT DIFFERENCE:",k,flush=True)
            raise AssertionError("Restored schema, privileges or data differ from source")
        assert snapshot("postgres")==before,"source changed during rehearsal"
        print(json.dumps({"status":"PASS GATE 4 POPULATED DATABASE RESTORE","tables_verified":len(tables),"policies_verified":len(before["policies"]),"settings_role_probes":len(source_settings_access)*2,"archive_bytes":archive.stat().st_size,"dump_seconds":round(dump_seconds,2),"restore_and_verify_seconds":round(time.monotonic()-restore_start,2),"scope":"synthetic, same-cluster separate database; no live recovery point"}))
    finally:
        query("postgres","DROP DATABASE "+target+" WITH (FORCE)",restore_role)
