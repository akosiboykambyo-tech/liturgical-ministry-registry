"use strict";
const {test}=require("node:test");
const assert=require("node:assert/strict");
const fs=require("node:fs");
const path=require("node:path");
const read=p=>fs.readFileSync(path.join(__dirname,"..",p),"utf8");
const members=read("app/admin/members/page.tsx"),detail=read("app/admin/members/[id]/page.tsx"),quick=read("app/admin/verify/page.tsx"),drawer=read("components/member-detail-drawer.tsx"),actions=read("lib/verify-actions.ts");
test("released member edit/delete route through guarded RPC; no table mutation",()=>{
 assert.match(members,/registryAdminWrite\("save"/);assert.match(members,/registryAdminWrite\("delete"/);
 assert.match(detail,/registryAdminWrite\("save"/);
 for(const source of [members,detail,drawer,actions]) assert.doesNotMatch(source,/\.from\(["'](?:members|member_ministries)["']\)[\s\n]*\.(?:update|insert|upsert|delete)\(/);
});
test("legacy member-wide evidence handlers removed; exact assignment attachment only",()=>{
 assert.doesNotMatch(detail,/const handleUpload =|const handleDeleteDocument =/);
 assert.match(drawer,/attachRecommendationLetter\(\[selectedMembership.id\], file\)/);
 assert.match(drawer,/registryAdminWrite\("detach", \{[\s\S]*?membership_id: selectedMembership.id/);
 assert.match(drawer,/Immutable attachments require a documented correction/);
});
test("legacy quick-scan cannot bypass selected-assignment review",()=>{
 assert.match(quick,/Verification is temporarily unavailable/);
 assert.doesNotMatch(quick,/:\s*<LegacyQuickScanMatrixPage/);
 const block=quick.split("const handleMassUpload =")[1].split("\n  return (")[0];
 assert.doesNotMatch(block,/\.update\(|\.upload\(/);assert.match(block,/secure Verification workspace/);
 assert.match(actions,/Member-wide approval is disabled/);assert.doesNotMatch(actions,/\.from\("members"\)/);
});
