"use strict";
const {test}=require("node:test");const assert=require("node:assert/strict");const fs=require("node:fs");const path=require("node:path");
const read=p=>fs.readFileSync(path.join(__dirname,"..",p),"utf8");
const add=read("app/admin/members/add/page.tsx"),csv=read("app/admin/import/page.tsx"),helper=read("lib/duplicate-check.ts");
test("registration intake is validated, routed to guarded creation and never approves",()=>{
 assert.ok(add.indexOf("validateRegistrationIntake(")<add.indexOf("await importSingleMember("));assert.match(add,/Awaiting separate review and per-ministry approval/);
 assert.match(helper,/registryAdminWrite<[^>]+>\("create"/);assert.doesNotMatch(helper,/\.from\("members"\)\s*\.insert/);
});
test("legacy renewal and review mutation remain disabled in protected mode",()=>{
 for(const handler of ["saveStagedReviewCases","processRenewalBatch"]){
  const i=csv.indexOf("const "+handler+" = async () => {");assert.ok(i>=0);
  assert.match(csv.slice(i,i+400),/if \(secureMinistryVerificationEnabled\)/);assert.match(csv.slice(i,i+400),/return;/);
 }
});
test("released CSV registration and exception decisions use guarded RPCs",()=>{
 assert.match(csv,/registryAdminWrite<[^>]+>\("import_begin"/);assert.match(csv,/registryAdminWrite\("import_finish"/);
 assert.match(csv,/registryAdminWrite\("merge"/);assert.match(csv,/registryAdminWrite\("create"/);
 assert.match(csv,/if \(!rows.length \|\| processing \|\| importInFlightRef.current \|\| importBlocked \|\| !importConfirmed\) return/);
 assert.doesNotMatch(csv,/\.from\("members"\)\s*\.insert/);
});
