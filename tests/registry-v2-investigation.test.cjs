const test=require("node:test"),assert=require("node:assert/strict"),fs=require("node:fs"),path=require("node:path"),Module=require("node:module"),ts=require("typescript");
const root=path.resolve(__dirname,"..");
const read=f=>fs.readFileSync(path.join(root,f),"utf8");
const src=path.join(root,"lib/registry-v2-investigation.ts");
const m=new Module(src,module);m.filename=src;m.paths=module.paths;
m._compile(ts.transpileModule(read("lib/registry-v2-investigation.ts"),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2020}}).outputText,src);
const {investigationGaps,investigationPayload,emptyInvestigation,IDENTITY_PROOFS}=m.exports;
const parishes=["Synthetic A","Synthetic B"],ids=["m1"],today="2026-12-26",submitted="2026-12-20";
const complete=()=>({contacts:{"Synthetic A":{contact:"Office A",contacted_on:"2026-12-21"},"Synthetic B":{contact:"Office B",contacted_on:"2026-12-22"}},
 compared:["m1"],identity_proof:"baptismal_record_seen",identity_confirmed_on:"2026-12-22",priest_name:"Synthetic Priest",priest_recommended_on:"2026-12-23",approval_reference:"SYN-1",approved_on:"2026-12-24"});
const gaps=d=>investigationGaps(d,parishes,ids,submitted,today);
test("an empty record lists every step; a complete one lists none",()=>{
 assert.equal(gaps(emptyInvestigation()).length,6);
 assert.deepEqual(gaps(complete()),[]);
 assert.equal(investigationPayload(complete(),parishes,ids).parish_contacts.length,2);
});
test("approval must be last, for this case, and not in the future",()=>{
 assert.match(gaps({...complete(),approved_on:"2026-12-21"}).join(),/after the checks/);
 assert.match(gaps({...complete(),approved_on:"2026-12-19"}).join(),/not an earlier one/);
 assert.match(gaps({...complete(),approved_on:"2026-12-27"}).join(),/future/);
 assert.match(gaps({...complete(),compared:[]}).join(),/Compare every/);
});
test("the release SQL carries the reviewed source and matches the screen",()=>{
 const candidate=read("docs/sql/rc1-consolidated-operational.CANDIDATE.sql"),source=read("docs/sql/rc1-v2-documented-investigation.REVIEW-ONLY.sql");
 const tranche=candidate.slice(candidate.indexOf("-- Ordered tranche 15"));
 for(const name of ["v2_check_investigation","v2_required_parishes","v2_decision_allowed","v2_set_backup_administrator","registry_decide_identity_case_v2","registry_list_decided_cases_v2","registry_get_parish_history_v2"]){
  const at=s=>{const i=s.search(new RegExp("CREATE FUNCTION [a-z_]+\\."+name+"\\("));assert.ok(i>0,name);return s.slice(i,s.indexOf("$$;",i));};
  assert.equal(at(tranche),at(source),name+" drifted from its reviewed source");
 }
 for(const proof of Object.keys(IDENTITY_PROOFS))assert.ok(source.includes("'"+proof+"'"));
 // Parish history stays off public pages.
 for(const f of ["app/verify/page.tsx","app/api/verify/route.ts"])assert.doesNotMatch(read(f),/parish_history|v2_case_investigations/);
 // The last write guard must use the documented-decision rule, never a bare bypass.
 const guard=candidate.slice(candidate.lastIndexOf("FUNCTION registry_private.v2_guard()"));
 assert.equal(guard.split("v2_decision_allowed(c,p.actor_id").length-1,2);
 // A parish can change only with a documented decision naming that member.
 assert.match(guard,/NEW\.parish IS DISTINCT FROM OLD\.parish\s+THEN EXISTS\(SELECT 1 FROM registry_private\.v2_case_investigations i[\s\S]*?i\.target_member_id=NEW\.id/);
});
