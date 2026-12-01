"""Disposable synthetic benchmark, no production access or SLA claims."""
import csv
import hashlib
import importlib.util
import io
import json
import pathlib
import subprocess
import time
import uuid
spec=importlib.util.spec_from_file_location("fixture_csv",pathlib.Path(__file__).with_name("rc1-v2-fixture-csv.py"))
mod=importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
owner="30000000-0000-0000-0000-000000000004"
def sql(stmt):
    p=subprocess.run(["psql","-X","-Atq","-v","ON_ERROR_STOP=1","-d","lmr_v2_disposable"],input=stmt+"\n",check=True,capture_output=True,text=True,timeout=240)
    return p.stdout.strip()
assert sql("select current_database()||':'||(select marker from registry_private.v2_disposable_fixture);")=="lmr_v2_disposable:synthetic-rc1-v2"
assert sql("select count(*) from public.members;")=="25000"
raw_rows=json.loads(sql("""select jsonb_agg(to_jsonb(q) order by q.first_name,q.last_name) from (
 select distinct first_name,last_name from public.members where parish like 'Synthetic diverse parish %'
 order by first_name,last_name limit 100) q;"""))
assert len(raw_rows)==100
out=io.StringIO(newline="")
w=csv.writer(out,lineterminator="\r\n")
w.writerow(mod.HEADER)
for r in raw_rows:
    w.writerow([r["first_name"],r["last_name"],"Synthetic incoming parish",2026,"Mother Butler Guild",""])
raw=out.getvalue().encode("utf-8")
rows=mod.parse(raw)
data=json.dumps(rows,ensure_ascii=False).encode("utf-8").hex()
mid=sql(f"select registry_private.v2_issue_fixture_csv_manifest('{owner}','diverse-25k.csv',decode('{raw.hex()}','hex'),convert_from(decode('{data}','hex'),'UTF8')::jsonb);")
uuid.UUID(mid)
def invoke(expression):
    # One separate transaction per request; psql startup is included in client timing.
    return json.loads(sql(f"begin; set local role authenticated; set local request.jwt.claim.sub='{owner}'; select {expression}; commit;"))
samples=[]
for r in rows[::5]:
    p=json.dumps(r,ensure_ascii=False).encode("utf-8").hex()
    start=time.perf_counter()
    result=invoke(f"public.registry_submit_registration_v2('{uuid.uuid4()}',convert_from(decode('{p}','hex'),'UTF8')::jsonb)")
    samples.append((time.perf_counter()-start)*1000)
    assert result["status"]=="review_required"
start=time.perf_counter()
result=invoke(f"public.registry_submit_manifest_chunk_v2('{uuid.uuid4()}','{mid}',array(select generate_series(1,100)))")
elapsed=(time.perf_counter()-start)*1000
assert result["summary"]["status"]=="completed"
assert result["summary"]["review_required"]==100
assert result["summary"]["created"]==0
assert sql("select count(*) from public.members;")=="25000"
assert sql("select count(*) from registry_private.identity_write_permits;")=="0"
assert sql(f"select file_sha256 from registry_private.v2_csv_manifests where id='{mid}';")==hashlib.sha256(raw).hexdigest()
# nearest-rank empirical p95, only 20 measurements; no general SLA inference.
ordered=sorted(samples)
p95=ordered[18]
print(f"DIVERSE BENCHMARK: members=25000 samples={len(samples)} single_p95_ms={p95:.2f} single_max_ms={ordered[-1]:.2f} chunk_100_ms={elapsed:.2f}",flush=True)
print(f"DIVERSE TARGET: single_p95={'MET' if p95<=2000 else 'NOT_MET'} chunk100={'MET' if elapsed<=20000 else 'NOT_MET'}",flush=True)
print("PASS DIVERSE MANIFEST: all 100 rows retain distinct source ordinals and review cases; no business record or permit leakage",flush=True)
