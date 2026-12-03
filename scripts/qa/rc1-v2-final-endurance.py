"""Disposable SQL-only acceptance; no remote credentials or actual records."""
import concurrent.futures
import json
import subprocess
import time
import uuid
import math
A="30000000-0000-0000-0000-000000000001"
D="30000000-0000-0000-0000-000000000004"
B="30000000-0000-0000-0000-000000000002"
def sql(stmt):
    r=subprocess.run(["psql","-X","-Atq","-v","ON_ERROR_STOP=1","-d","lmr_v2_disposable"],input="\\set VERBOSITY verbose\n"+stmt+"\n",text=True,capture_output=True,timeout=180)
    if r.returncode:
        raise RuntimeError(r.stderr)
    return r.stdout.strip()
assert sql("select current_database()||':'||(select marker from registry_private.v2_disposable_fixture);")=="lmr_v2_disposable:synthetic-rc1-v2"
assert sql("select count(*) from public.members;")=="25000"
def invoke(actor,expr):
    return json.loads(sql(f"begin; set local role authenticated; set local request.jwt.claim.sub='{actor}'; select {expr}; commit;"))
def lit(value):
    return "'"+str(value).replace("'","''")+"'"
def payload(data):
    return "convert_from(decode("+lit(json.dumps(data,ensure_ascii=False).encode().hex())+",'hex'),'UTF8')::jsonb"
def safe_retry(actor,expr):
    for attempt in range(12):
        try:
            return invoke(actor,expr),attempt
        except RuntimeError as exc:
            if "55P03" not in str(exc): raise
            time.sleep(0.15*(attempt+1))
    raise AssertionError("Retry budget exhausted")
m=json.loads(sql("select to_jsonb(m) from registry_private.v2_csv_manifests m where file_name='manifest-3000.csv';"))
mid=str(uuid.UUID(m["id"])); bid=str(uuid.UUID(m["batch_id"]))
assert m["row_count"]==3000
assert sql(f"select count(*) from registry_private.v2_import_rows where batch_id='{bid}';")=="0"
assert sql("select count(*) from public.members where first_name='ManifestLarge' and last_name='SyntheticCase';")=="0"
# Use one existing verified correction fixture for routine metadata maintenance.
subject=sql("select id from public.members where first_name='HardeningA' and last_name='EvidenceTest' order by id limit 1;")
uuid.UUID(subject)
old_subject=json.loads(sql(f"select registry_private.v2_subject('{subject}',false);"))
# Create a separate correction case before the endurance run, with no matching change to actual identity.
correction={"first_name":"HardeningRecheck","last_name":old_subject["last_name"],"parish":old_subject["parish"]}
case=invoke(D,f"public.registry_submit_identity_change_v2('{uuid.uuid4()}','{subject}',{payload(correction)},{payload(old_subject)})")
assert case["status"]=="review_required"
cid=str(uuid.UUID(case["case_id"]))
# Use supported hold decision concurrently with intake and metadata save.
before=int(sql("select count(*) from public.members;"))
cases_before=int(sql("select count(*) from registry_private.identity_review_cases;"))
samples=[]; retries=0; first_outcome=None; start=time.perf_counter()
def chunk(lo,hi,k):
    return f"public.registry_submit_manifest_chunk_v2('{k}','{mid}',array(select generate_series({lo},{hi})))"
for index in range(30):
    lo=index*100+1; hi=lo+99; k=uuid.uuid4(); expr=chunk(lo,hi,k)
    t=time.perf_counter()
    if index==10:
        # Four real concurrent connections: import, another intake, reviewer hold, and nonidentity save.
        other={"first_name":"MixedConcurrent","last_name":"IndependentFixture","parish":"Synthetic QA","ministries":["Mother Butler Guild"],"service_year":2026}
        ops=[(A,expr),(D,f"public.registry_submit_registration_v2('{uuid.uuid4()}',{payload(other)})"),
             (B,f"public.registry_resolve_identity_review_v2('{uuid.uuid4()}','{cid}',{case['version']},'hold',NULL,'Synthetic independent review hold during import.')"),
             (D,f"public.registry_admin_member_write_v1('save',{payload({'member_id':subject,'notes':'Synthetic concurrent maintenance'})})")]
        with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
            jobs=[pool.submit(safe_retry,a,e) for a,e in ops]
            results=[j.result() for j in jobs]
        result,attempts=results[0]
        assert results[1][0]["status"]=="created",results[1]
        assert results[2][0]["status"] in ("held","pending","stale"),results[2]
        assert sql(f"select notes from public.members where id='{subject}';")=="Synthetic concurrent maintenance"
        assert json.loads(sql(f"select registry_private.v2_subject('{subject}',false);"))==old_subject
        retries+=sum(x[1] for x in results[1:])
        print("PASS MIXED WORKLOAD: concurrent CSV, individual intake, independent hold and metadata edit preserve subject",flush=True)
    else:
        result,attempts=safe_retry(A,expr)
    samples.append((time.perf_counter()-t)*1000); retries+=attempts
    assert len(result["rows"])==100
    assert [r["row_number"] for r in result["rows"]]==list(range(lo,hi+1))
    assert result["summary"]["not_submitted"]==3000-hi
    assert result["summary"]["rejected"]==0
    if index==0:
        first_outcome=result
    if index in (4,14,29):
        # A restarted client can recover committed progress and replay exact last chunk.
        snapshot=invoke(A,f"public.registry_get_manifest_v2('{mid}')")
        assert snapshot["summary"]["not_submitted"]==3000-hi
        assert invoke(A,expr)==result
        assert invoke(A,chunk(lo,hi,uuid.uuid4()))["rows"]==result["rows"]
        print(f"PASS ENDURANCE RESUME: {hi}/3000 committed; exact and new-key replay preserve outcomes",flush=True)
assert result["summary"]["status"]=="completed"
assert result["summary"]["created"]==1 and result["summary"]["review_required"]==2999
assert sql(f"select count(*) from registry_private.v2_import_rows where batch_id='{bid}';")=="3000"
assert sql(f"select count(distinct (outcome->>'case_id')) from registry_private.v2_import_rows where batch_id='{bid}' and outcome->>'status'='review_required';")=="2999"
assert sql(f"select count(*) from registry_private.v2_import_rows r join registry_private.v2_csv_manifest_rows m on m.manifest_id='{mid}' and m.row_number=r.row_number where r.batch_id='{bid}' and r.payload_digest=m.payload_digest;")=="3000"
assert int(sql("select count(*) from public.members;"))==before+2
assert sql("select count(*) from registry_private.identity_write_permits;")=="0"
assert int(sql("select count(*) from registry_private.identity_review_cases;"))>=cases_before+2999
ordered=sorted(samples);p95=ordered[math.ceil(len(ordered)*.95)-1]
print(f"ENDURANCE BENCHMARK: rows=3000 chunks=30 elapsed_s={time.perf_counter()-start:.2f} chunk_p95_ms={p95:.2f} chunk_max_ms={ordered[-1]:.2f} retries={retries}",flush=True)
print(f"ENDURANCE TARGET: chunk_p95={'MET' if p95<=20000 else 'NOT_MET'}",flush=True)
print("PASS ENDURANCE: 3000 source rows executed, one new member and 2999 independent cases, no lost rows or residual permits",flush=True)
