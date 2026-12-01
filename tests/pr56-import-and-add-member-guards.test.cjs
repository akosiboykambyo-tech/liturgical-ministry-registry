"use strict";
const {test}=require("node:test");
const assert=require("node:assert/strict");
const fs=require("node:fs");
const path=require("node:path");
const read=(p)=>fs.readFileSync(path.join(__dirname,"..",p),"utf8");
const add=read("app/admin/members/add/page.tsx");
const csv=read("app/admin/import/page.tsx");
const intake=read("components/registry-v2-import.tsx");
const writes=read("lib/registry-admin-writes.ts");
function segment(source,start,end){
 const a=source.indexOf(start),b=source.indexOf(end,a+start.length);
 assert.ok(a>=0&&b>a,"Missing handler "+start);
 return source.slice(a,b);
}
test("individual intake uses authoritative v2 RPC and cannot fall back after a v2 failure",()=>{
 const body=segment(add,"const handleSubmit = async","\n  return (");
 assert.match(body,/e\.preventDefault\(\)/);
 assert.match(body,/if \(submitting \|\| v2Flight\.current\) return/);
 assert.match(body,/validateRegistrationIntake/);
 assert.match(body,/normalizeApprovedMinistries/);
 assert.match(body,/if \(registryV2Enabled\)/);
 assert.match(body,/"registry_submit_registration_v2"/);
 assert.match(body,/return; \/\/ Never fall back to legacy intake on v2 failure/);
 assert.ok(body.indexOf("registry_submit_registration_v2")<body.indexOf("importSingleMember("));
 assert.doesNotMatch(body,/\.from\(|\.insert\(|\.upsert\(/);
});
test("legacy CSV and duplicate handlers are blocked under v2; renewal handlers retain secure-mode guards",()=>{
 for(const handler of ["runImport","resolveMerge","resolveKeepSeparate"]){
  const start=csv.indexOf("const "+handler+" = async () => {");
  assert.ok(start>=0);
  assert.match(csv.slice(start,start+350),/if \(registryV2Enabled\) \{[\s\S]*?return;/);
 }
 assert.match(csv,/const resolveDiscard = \(\) => \{\s*if \(registryV2Enabled\)/);
 for(const handler of ["saveStagedReviewCases","processRenewalBatch"]){
  const start=csv.indexOf("const "+handler+" = async () => {");
  assert.ok(start>=0);
  assert.match(csv.slice(start,start+350),/if \(secureMinistryVerificationEnabled\) \{[\s\S]*?return;/);
 }
 assert.match(csv,/registryV2Enabled && activeTab === "import" && <RegistryV2Import/);
 assert.match(csv,/registryV2Enabled && activeTab === "pending" && <RegistryV2Review/);
 assert.match(intake,/registry_submit_manifest_chunk_v2/);
 assert.match(intake,/if \(!selected \|\| !confirmed\) return/);
 assert.match(writes,/"registry_admin_member_write_v1"/);
 const writeBody=writes.slice(writes.indexOf("export async function registryAdminWrite"));
 assert.ok(writeBody.startsWith("export async function registryAdminWrite"));
 assert.doesNotMatch(writeBody,/\.from\(/);
 const renew=segment(csv,"const processRenewalBatch = async","const runImport = async");
 assert.match(renew,/upsert: false/);
 assert.match(renew,/process_recommendation_renewal_batch/);
 assert.doesNotMatch(renew,/\.remove\(\[storagePath\]\)/);
 assert.match(renew,/private letter was retained/);
});
