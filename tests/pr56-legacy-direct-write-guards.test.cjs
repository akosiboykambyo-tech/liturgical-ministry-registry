"use strict";
const { test }=require("node:test");
const assert=require("node:assert/strict");
const fs=require("node:fs");
const path=require("node:path");
const root=path.join(__dirname,"..");
const read=(file)=>fs.readFileSync(path.join(root,file),"utf8");
const members=read("app/admin/members/page.tsx");
const detail=read("app/admin/members/[id]/page.tsx");
const quick=read("app/admin/verify/page.tsx");
const drawer=read("components/member-detail-drawer.tsx");
const actions=read("lib/verify-actions.ts");
// Current secure contract: guarded RPCs are allowed, direct table writes
// and member-wide document/status changes are not. Do not require the retired
// temporary feature-flag guards to reappear.
function between(source,start,end){
 const a=source.indexOf(start),b=source.indexOf(end,a+start.length);
 assert.ok(a>=0&&b>a,"missing handler boundaries: "+start);
 return source.slice(a,b);
}
test("identity corrections and record deletion use guarded paths",()=>{
 const save=between(members,"const handleSaveEdit = async","const handleDelete = async");
 const del=between(members,"const handleDelete = async","\n  return (");
 assert.match(save,/if\s*\(registryV2Enabled\)/);
 assert.ok(save.indexOf("submitRegistryIdentityCorrection(")<save.indexOf('registryAdminWrite("save"'));
 assert.match(save,/submitRegistryIdentityCorrection\([\s\S]*?return;/);
 assert.match(del,/if\s*\(registryV2Enabled\)\s*\{[\s\S]*?return;/);
 assert.ok(del.indexOf("if(registryV2Enabled)")<del.indexOf('registryAdminWrite("delete"'));
 for(const src of [save,del]) assert.doesNotMatch(src,/\.from\(|\.update\(|\.insert\(|\.delete\(/);
});
test("member-wide documents have no legacy upload/delete handler",()=>{
 assert.doesNotMatch(detail,/const handleUpload =|const handleDeleteDocument =|registryAdminWrite\("document"/);
 const attach=between(drawer,"const handleUpload = async","const handleDeleteDocument = async");
 const detach=between(drawer,"const handleDeleteDocument = async","const publicVerifyUrl");
 assert.match(attach,/selectedMembership\?\.id/);
 assert.match(attach,/if \(selectedMembership\.document_url\)[\s\S]*?return;/);
 assert.match(attach,/attachRecommendationLetter\(\[selectedMembership\.id\], file\)/);
 assert.match(detach,/startsWith\("attachments\/"\)[\s\S]*?return;/);
 assert.match(detach,/registryAdminWrite\("detach",\s*\{[\s\S]*?membership_id: selectedMembership\.id/);
 for(const src of [attach,detach])assert.doesNotMatch(src,/\.from\(|\.upload\(|\.remove\(|\.update\(|\.delete\(/);
});
test("mass upload and one-click approval cannot change member-wide status",()=>{
 const mass=between(quick,"const handleMassUpload =","\n  return (");
 assert.match(mass,/secure Verification workspace/);
 assert.doesNotMatch(mass,/\.upload\(|\.update\(|registryAdminWrite\(/);
 assert.match(quick,/return secureMinistryVerificationEnabled\s*\? <SecureMinistryVerification/);
 assert.doesNotMatch(quick,/: <LegacyQuickScanMatrixPage/);
 const one=between(actions,"export async function quickVerifyMember","export async function revertToPending");
 assert.match(one,/Member-wide approval is disabled/);
 assert.doesNotMatch(one,/\.from\(|\.rpc\(|registryAdminWrite\(/);
 assert.match(actions,/if \(status === "New" \|\| status === "Renewed"\)/);
 const save=between(drawer,"const handleSave = async","const cancelNameEdit");
 assert.match(save,/submitRegistryIdentityCorrection/);
 assert.match(save,/registryAdminWrite\("save"/);
 assert.doesNotMatch(save,/\.from\(|\.update\(|\.upsert\(/);
});
