#!/usr/bin/env python3
"""Single Gate 5 decision report; reads Git and CI results only.
Never invokes database, cloud, migration, deployment or credential tools.
A green evidence-generation job is NOT an operational release authorization.
"""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import sys

root = Path(__file__).resolve().parents[2]
os.chdir(root)
def git(*args):
    return subprocess.check_output(["git", *args], text=True).strip()
def require(ok, message):
    if not ok:
        raise RuntimeError(message)
contract = json.loads(Path("docs/release/rc1-gate5-operational-contract.json").read_text())
require(contract["schema_version"] == 1, "Unexpected contract version")
sha = git("rev-parse", "HEAD")
require(sha == os.environ["EXPECTED_SHA"], "Checkout does not match workflow commit")
results = json.loads(os.environ["SUITE_RESULTS"])
required = ["offline", "signed", "sql", "dependencies", "migration", "recovery"]
require(set(results) == set(required), "Suite inventory mismatch")
test_pass = all(results[k]["result"] == "success" for k in required)
# Hash the exact reviewed inputs, not a fabricated operational migration.
inputs = contract["ordered_review_inputs"]
require(len(inputs) == 15 and len({x["path"] for x in inputs}) == 15, "Review input inventory changed")
require([x["path"] for x in inputs][-4:] == [
    "docs/sql/annual-validity-enforcement.REVIEW-ONLY.sql",
    "docs/sql/rc1-v2-annual-dependency-hardening.REVIEW-ONLY.sql",
    "docs/sql/staff-access-provisioning.REVIEW-ONLY.sql",
    "docs/sql/rc1-v2-documented-investigation.REVIEW-ONLY.sql",
], "Annual/staff review input ordering drift")
inputs = inputs + [{"path": contract["inventory"], "purpose": "Read-only catalog inventory"}]
manifest = []
for item in inputs:
    p = Path(item["path"])
    require(p.is_file() and not p.is_symlink() and p.name.endswith(".REVIEW-ONLY.sql"), "Unexpected input "+str(p))
    manifest.append({**item, "sha256": hashlib.sha256(p.read_bytes()).hexdigest()})
bundle_digest = hashlib.sha256(json.dumps(manifest, sort_keys=True, separators=(",", ":")).encode()).hexdigest()
blockers = contract["operational_blockers"]
require([b["id"] for b in blockers] == ["OP-01","OP-02","OP-03","OP-04","OP-05","OP-06"], "Operational checklist drift")
# These source-derived checks are independent of the checklist's labels.
# Existing fixtures intentionally refuse hosted databases. Do not convert
# these into executable production SQL or enable production from this workflow.
activation_paths = [
    "lib/registry-v2-client.ts",
    "app/api/admin/registry-v2/manifest/route.ts",
    "app/api/admin/staff-access/route.ts",
    "lib/registry-v2-release-policy.ts",
    "lib/registry-v2-release-server.ts",
    "app/api/admin/registry-v2/readiness/route.ts"
]
loopback_only = []
for p in activation_paths:
    s = Path(p).read_text()
    if "LMR_V2_DISPOSABLE" in s and "localhost" in s:
        loopback_only.append(p)
base = contract["production_reference_base"]
changed = git("diff", "--name-only", "--diff-filter=AM", base, sha, "--", "supabase/migrations").splitlines()
observations = [
    "New or modified operational migration paths: " + (", ".join(changed) or "NONE"),
    "Local fixture guard sources: " + (", ".join(loopback_only) or "shared policy; inspect exact activation source"),
    "Target-bound restricted activation source: " + ("present; live configuration and approval unverified" if Path("lib/registry-v2-release-server.ts").is_file() else "absent"),
]
# Do not infer independent or institutional sign-off from a file edit,
# a CI status, or self-review. The workflow cannot verify private recovery
# and formal human approvals. It never emits GO or authorizes deployment.
disposition = "HOLD — operational evidence and independent review required" if test_pass else "HOLD — automated acceptance incomplete"
lines = [
    "# Consolidated RC1 acceptance",
    "",
    "Candidate: \x60" + sha + "\x60",
    "",
    "**Automated acceptance: " + ("PASS" if test_pass else "FAIL") + "**",
    "",
    "**Gate 5 / Production disposition: " + disposition + "**",
    "",
    "| Suite | Result |", "|---|---|",
]
for name in required:
    lines.append("| " + name + " | " + results[name]["result"] + " |")
lines += ["", "## Operational readiness observations", ""] + ["- "+x for x in observations]
lines += ["", "## Remaining operational evidence (one combined acceptance record)", "",
          "Institutional direction: " + contract["institutional_direction"] + ".", "",
          "| ID | Required evidence | Recorded status |", "|---|---|---|"]
for b in blockers:
    lines.append("| "+b["id"]+" | "+b["evidence"]+" | "+b["status"]+" |")
lines += ["", "## Ordered review-input inventory", "",
          "Bundle SHA-256: \x60"+bundle_digest+"\x60",
          "", "These are review-only source files, not an executable operational migration.", "",
          "| Review input | SHA-256 |", "|---|---|"]
for item in manifest:
    lines.append("| \x60"+item["path"]+"\x60 | \x60"+item["sha256"]+"\x60 |")
lines += ["", "No remote services, migrations, grants, or deployments are performed.",
          "A successful report generation confirms the automated suites, not Gate 5 closure."]
summary = "\n".join(lines)+"\n"
with open(os.environ["GITHUB_STEP_SUMMARY"],"a",encoding="utf8") as f:
    f.write(summary)
print("Automated acceptance:", "PASS" if test_pass else "FAIL")
print("Gate 5 disposition:", disposition)
print("Review input bundle SHA-256:", bundle_digest)
# All existing automated suites remain mandatory. The workflow must fail if
# any is failed, skipped or cancelled; its green status never implies GO.
sys.exit(0 if test_pass else 1)
