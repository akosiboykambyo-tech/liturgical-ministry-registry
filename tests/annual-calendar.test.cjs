const test=require("node:test");
const assert=require("node:assert/strict");
const fs=require("node:fs");
const path=require("node:path");
const ts=require("typescript");
const source=fs.readFileSync(path.join(__dirname,"../lib/annual-calendar.ts"),"utf8");
const transpiled=ts.transpileModule(source,{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2020},reportDiagnostics:true});
assert.equal((transpiled.diagnostics??[]).filter(d=>d.category===ts.DiagnosticCategory.Error).length,0);
const mod={exports:{}};
new Function("exports","module","require",transpiled.outputText)(mod.exports,mod,require);
const c=mod.exports;
test("strict Manila date and leap-year validation",()=>{
 assert.equal(c.validDate("2027-02-29"),false);
 assert.equal(c.validDate("2028-02-29"),true);
 assert.equal(c.validDate("2027-13-01"),false);
 assert.equal(c.manilaDate("2027-01-01T16:00:00Z"),"2027-01-02");
 assert.equal(c.nextDay("2028-02-29"),"2028-03-01");
});
test("all-day exclusive end includes the last local date only",()=>{
 const f={...c.initialFields("2027-01-01"),title:"Formation",category:"Formation",end_date:"2027-01-02",all_day:true};
 const e=c.toEventInput(f);
 assert.equal(e.ends_at,"2027-01-03T00:00:00+08:00");
 assert.equal(c.onDay(e,"2027-01-02"),true);
 assert.equal(c.onDay(e,"2027-01-03"),false);
});
test("reject invalid and zero-duration times",()=>{
 const f={...c.initialFields("2027-01-01"),title:"Meeting",category:"Meeting"};
 assert.throws(()=>c.toEventInput({...f,end_time:f.start_time}));
 assert.throws(()=>c.toEventInput({...f,start_time:"24:00"}));
});
test("CSV maps active ministries and creates drafts",()=>{
 const catalog=[{id:"m1",name:"Ministry A",active:true},{id:"m2",name:"Ministry B",active:true}];
 const headers=["title","category","start_date","all_day","organizer","participating_ministries"];
 const r=c.csvToInputs([headers,["Training","Formation","2027-01-01","true","Ministry A","Ministry B|Ministry B"]],catalog);
 assert.equal(r.errors.length,0);assert.equal(r.events[0].organizer_ministry_id,"m1");
 assert.deepEqual(r.events[0].participating_ministries,["m2"]);assert.equal(r.events[0].status,"draft");
});
test("CSV rejects invalid dates, unknown ministries and duplicate headers",()=>{
 const headers=["title","category","start_date","all_day","organizer"];
 assert.equal(c.csvToInputs([headers,["A","Meeting","2027-02-29","true","Office"]],[]).errors.length,1);
 assert.equal(c.csvToInputs([headers,["A","Meeting","2027-01-01","true","Unknown"]],[]).errors.length,1);
 assert.equal(c.csvToInputs([[...headers,"title"],["A","Meeting","2027-01-01","true","Office","B"]],[]).errors.length,1);
});

test("organizational scope validates parish and diocesan organizers",()=>{
 const f={...c.initialFields("2027-01-01"),title:"Meeting",category:"Meeting"};
 assert.throws(()=>c.toEventInput({...f,activity_level:"parish"}));
 assert.throws(()=>c.toEventInput({...f,activity_level:"diocesan"}));
 assert.throws(()=>c.toEventInput({...f,activity_level:"ministry"}));
 const parish=c.toEventInput({...f,activity_level:"parish",organizer_parish:"p1"});
 assert.equal(parish.organizer_parish_id,"p1");
 assert.equal(parish.organizer_ministry_id,null);
 assert.equal(parish.activity_level,"parish");
 const diocesan=c.toEventInput({...f,activity_level:"diocesan",organizer_body:"Pastoral office",participation:"selected",participating_parishes:["p1"]});
 assert.equal(diocesan.organizer_body,"Pastoral office");
 assert.deepEqual(diocesan.participating_parishes,["p1"]);
 assert.throws(()=>c.toEventInput({...f,participation:"selected"}));
 assert.throws(()=>c.toEventInput({...f,participating_parishes:["p1"]}));
});
test("CSV scoped parish and diocesan entries reuse directory and reject unknown parishes",()=>{
 const headers=["title","category","start_date","all_day","activity_level","organizing_parish","organizing_office","participation","participating_parishes"];
 const parishes=[{id:"p1",name:"Parish A",active:true}];
 const result=c.csvToInputs([headers,["Formation","Meeting","2027-01-02","true","parish","Parish A","","host",""],["Assembly","Meeting","2027-01-03","true","diocesan","","Pastoral office","selected","Parish A"]],[],parishes);
 assert.equal(result.errors.length,0);
 assert.equal(result.events[0].organizer_parish_id,"p1");
 assert.deepEqual(result.events[1].participating_parishes,["p1"]);
 assert.equal(result.events[1].status,"draft");
 assert.equal(c.csvToInputs([headers,["Formation","Meeting","2027-01-02","true","parish","Unknown","","host",""]],[],parishes).errors.length,1);
});

test("calendar search matches words across activity fields in any order",()=>{
 const fields=["Diocesan Formation Workshop","San Roque Cathedral Parish","Assembly"];
 assert.equal(c.matchesCalendarSearch("ROQUE workshop",fields),true);
 assert.equal(c.matchesCalendarSearch("formation   diocesan",fields),true);
 assert.equal(c.matchesCalendarSearch("missing workshop",fields),false);
 assert.equal(c.matchesCalendarSearch("   ",fields),true);
});
test("calendar search handles punctuation and Unicode without searching omitted fields",()=>{
 const fields=["Sto. Niño Formation","COWL-DOK",null,undefined];
 assert.equal(c.matchesCalendarSearch("niño sto.",fields),true);
 assert.equal(c.matchesCalendarSearch("COWL-DOK",fields),true);
 assert.equal(c.matchesCalendarSearch("internal secret",fields),false);
});
