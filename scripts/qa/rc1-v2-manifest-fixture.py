"""Generate and issue synthetic CSV manifests in the dedicated CI database.
No input paths, remote URLs, real records or production credentials accepted.
"""
import csv
import importlib.util
import io
import json
import pathlib
import subprocess
import hashlib
import uuid

spec = importlib.util.spec_from_file_location("fixture_csv", pathlib.Path(__file__).with_name("rc1-v2-fixture-csv.py"))
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)
def sql(statement):
    p = subprocess.run(["psql", "-X", "-At", "-v", "ON_ERROR_STOP=1",
        "-d", "lmr_v2_disposable", "-c", statement], check=True, text=True, capture_output=True)
    return p.stdout.strip()
assert sql("select current_database()||':'||(select marker from registry_private.v2_disposable_fixture)") == "lmr_v2_disposable:synthetic-rc1-v2"
owner="30000000-0000-0000-0000-000000000001"
reviewer="30000000-0000-0000-0000-000000000002"
supervisor="30000000-0000-0000-0000-000000000003"
replacement="30000000-0000-0000-0000-000000000004"
other="30000000-0000-0000-0000-000000000005"
users=[owner,reviewer,supervisor,replacement,other]
for u in users:
    sql(f"insert into auth.users(id) values ('{u}'); insert into registry_private.registration_administrators(user_id,active) values ('{u}',true)")
for u in (reviewer,supervisor):
    sql(f"insert into registry_private.identity_reviewer_grants(user_id,granted_by) values ('{u}','{owner}')")
sql(f"insert into registry_private.v2_batch_supervisor_grants(user_id,granted_by) values ('{supervisor}','{owner}'),('{reviewer}','{owner}')")
def csv_bytes(rows):
    f=io.StringIO(newline="")
    w=csv.writer(f,lineterminator="\r\n")
    w.writerow(mod.HEADER)
    w.writerows(rows)
    return f.getvalue().encode("utf-8")
def issue(name, raw):
    rows=mod.parse(raw)
    payload=json.dumps(rows,ensure_ascii=False).encode("utf-8").hex()
    expr=f"registry_private.v2_issue_fixture_csv_manifest('{owner}','{name}',decode('{raw.hex()}','hex'),convert_from(decode('{payload}','hex'),'UTF8')::jsonb)"
    # stdin avoids exec argument limits for large CSV manifests.
    p=subprocess.run(["psql","-X","-At","-v","ON_ERROR_STOP=1","-d","lmr_v2_disposable"],input=f"select {expr};\n",check=True,text=True,capture_output=True)
    mid=str(uuid.UUID(p.stdout.strip()))
    assert sql(f"select file_sha256 from registry_private.v2_csv_manifests where id='{mid}'")==hashlib.sha256(raw).hexdigest()
    assert sql(f"select count(*) from registry_private.v2_csv_manifest_rows where manifest_id='{mid}'")==str(len(rows))
    return mid
raw=csv_bytes([
 ["ManifestIntake","SyntheticCase","QA parish","2026","Mother Butler Guild","quoted, note"],
 ["ManifestIntake","SyntheticCase","QA parish","2026","Ministry of Liturgical Music","line one\nline two"],
 ["ManifestInvalid","SyntheticCase","QA parish","not a year","Mother Butler Guild",""],
 ["ManifestResume","DifferentCase","QA parish","2026","Mother Butler Guild",""]])
mid=issue("manifest-recovery.csv",raw)
assert issue("manifest-recovery.csv",raw)==mid
assert mod.parse(raw)[1]["notes"]=="line one\nline two"
for bad in (b"wrong,header\n1,2", b"\xff", csv_bytes([["only one"]]), csv_bytes([["a","b","c","2026","Mother Butler Guild",""]]*3001)):
    try: mod.parse(bad)
    except (ValueError,UnicodeError,csv.Error): pass
    else: raise AssertionError("Malformed/overlimit CSV accepted")
# Maximum manifest size in rows, with distinct source ordinals retained.
large=csv_bytes([["ManifestLarge","SyntheticCase","QA parish","2026","Mother Butler Guild",str(i)] for i in range(3000)])
issue("manifest-3000.csv",large)
issue("manifest-third.csv",csv_bytes([["ThirdFixture","Only","QA parish","2026","Mother Butler Guild",""]]))
try: issue("manifest-fourth.csv",csv_bytes([["FourthFixture","Only","QA parish","2026","Mother Butler Guild",""]]))
except subprocess.CalledProcessError as e: assert "Active manifest limit reached" in e.stderr
else: raise AssertionError("Active manifest quota bypassed")
print("PASS MANIFEST PARSER: actual CSV bytes, quoted fields/newlines, SHA-256, idempotent issuance, malformed/3001-row rejection and active quota")
print("PASS MANIFEST LIMIT: 3000-row manifest materialized without grouping or row loss (not a full 3000-row execution benchmark)")
