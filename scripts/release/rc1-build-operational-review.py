#!/usr/bin/env python3
"""Build an offline, checksum-bound operational review package.
No DB connections, cloud APIs, credentials, production changes or GO verdict.
Private recovery and independent acceptance evidence must stay outside Git.
"""
import argparse
import hashlib
import json
import pathlib
import subprocess
import zipfile

ROOT=pathlib.Path(__file__).resolve().parents[2]
def git(*args):
    return subprocess.check_output(["git","-C",str(ROOT),*args],text=True).strip()
def fail(message):
    raise SystemExit(message)
def digest(data):
    return hashlib.sha256(data).hexdigest()
def read(rel):
    p=ROOT/rel
    if not p.is_file() or p.is_symlink():
        fail("Required reviewed input missing: "+rel)
    return p.read_bytes()
def load(rel):
    return json.loads(read(rel))
def compare_catalog(actual,expected):
    if isinstance(actual,list):
        if len(actual)!=1:
            fail("Expected exactly one metadata-only catalog result")
        actual=actual[0]
    if not isinstance(actual,dict):
        fail("Invalid catalog result")
    a=actual.get("catalog_fingerprints")
    b=expected["catalog_fingerprints"]
    if not isinstance(a,list) or len(a)!=len(b) or len({x.get("section") for x in a})!=len(a):
        fail("Catalog section inventory missing or ambiguous")
    observed={x["section"]:(x["objects"],x["sha256"]) for x in a}
    baseline={x["section"]:(x["objects"],x["sha256"]) for x in b}
    changed=sorted(k for k in observed.keys()|baseline.keys() if observed.get(k)!=baseline.get(k))
    if actual.get("version")!=expected["version"]:
        changed.insert(0,"server_version")
    return changed
def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--out",type=pathlib.Path,required=True,help="New ZIP file outside the repository")
    p.add_argument("--catalog-result",type=pathlib.Path,help="Fresh catalog-only JSON result, no business rows")
    args=p.parse_args()
    if git("status","--porcelain"):
        fail("Clean tracked and untracked checkout required before packaging")
    if args.out.resolve().is_relative_to(ROOT):
        fail("Package output must remain outside source control")
    if args.out.exists():
        fail("Refusing to overwrite existing package")
    sha=git("rev-parse","HEAD")
    contract=load("docs/release/rc1-gate5-operational-contract.json")
    baseline=load("docs/release/rc1-gate5-production-catalog-baseline.json")
    changed=None
    if args.catalog_result:
        changed=compare_catalog(json.loads(args.catalog_result.read_text()),baseline)
    paths=[i["path"] for i in contract["ordered_review_inputs"]]+[contract["inventory"],
        "docs/sql/annual-validity-operational.CANDIDATE.sql",
        "docs/sql/rc1-consolidated-operational.CANDIDATE.sql",
        "lib/registry-v2-release-policy.ts",
        "lib/registry-v2-release-server.ts",
        "lib/registry-v2-client.ts",
        "app/api/admin/registry-v2/readiness/route.ts",
        "app/api/admin/registry-v2/manifest/route.ts",
        "app/api/admin/staff-access/route.ts",
        "tests/rc1-v2-release-policy.test.cjs",
        "docs/release/2026-12-03-consolidated-operational-candidate.md",
        "docs/release/2026-12-03-migrated-volume-and-source-compatibility.md",
        "scripts/qa/rc1-migrated-volume-qa.cjs",
        "scripts/qa/rc1-consolidated-operational-qa.cjs",
        "tests/qa/rc1-atomic-25k-pre-v2-seed.sql",
        "tests/qa/rc1-native-distance-equivalence.sql",
        "docs/release/2026-12-03-annual-operational-tranche.md",
        "docs/release/rc1-gate5-operational-contract.json",
        "docs/release/rc1-gate5-production-catalog-fingerprint.sql",
        "docs/release/rc1-gate5-production-catalog-baseline.json",
        "docs/release/2026-12-01-gate5-operational-release-package.md",
        "docs/release/2026-12-01-approved-account-binding.md",
        "docs/release/2026-12-01-gate4-recovery-rehearsal.md"]
    if len(set(paths))!=len(paths):
        fail("Duplicate input path")
    content={path:read(path) for path in paths}
    migrations=git("diff","--name-only","--diff-filter=AM",contract["production_reference_base"],sha,"--","supabase/migrations").splitlines()
    manifest={"candidate":sha,"status":"HOLD","scope":"Review package, not approved operational migration or backup",
              "catalog_drift":"not checked against fresh source" if changed is None else changed,
              "migration_paths":migrations,"files":[{"path":k,"sha256":digest(v)} for k,v in content.items()],
              "remaining_evidence":[{"id":b["id"],"evidence":b["evidence"],"status":b["status"]} for b in contract["operational_blockers"]]}
    # Candidate SQL remains guarded and review-only. No credentials,
    # backup bytes, activation or implied sign-off are included.
    with zipfile.ZipFile(args.out,"x",compression=zipfile.ZIP_DEFLATED) as z:
        for path,blob in content.items():
            z.writestr(path,blob)
        z.writestr("MANIFEST.json",json.dumps(manifest,indent=2)+"\n")
    print(json.dumps({"candidate":sha,"package_sha256":digest(args.out.read_bytes()),
                      "files":len(content),"catalog_drift":manifest["catalog_drift"],"disposition":"HOLD"}))
    if changed:
        fail("Metadata drift detected: "+", ".join(changed))
if __name__=="__main__":
    main()
