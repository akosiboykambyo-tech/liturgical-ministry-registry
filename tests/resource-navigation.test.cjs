const test=require("node:test"),assert=require("node:assert/strict"),fs=require("node:fs"),path=require("node:path");
const {parseResourceDate,calendarForDate,ordoForDate}=require("../lib/resource-navigation.ts");
const {validOrdoDate}=require("../lib/ordo-feed.ts");
const source=f=>fs.readFileSync(path.join(__dirname,"..",f),"utf8");
test("shared resource dates reject malformed, repeated, ambiguous and out-of-range dates",()=>{
  for(const v of [undefined,["2026-12-18"],["2026-12-18","2026-12-19"],"2026-2-01","2026-02-29","2027-04-31","2026-13-01","1999-12-31","2100-01-01","2026-12-18T00:00:00Z","2026-12-18&x=1"," 2026-12-18","2026-12-18\n"]){
    assert.equal(parseResourceDate(v),null);if(typeof v==="string"){assert.equal(validOrdoDate(v),false);assert.equal(calendarForDate(v),"/calendar");assert.equal(ordoForDate(v),"/ordo");}
  }
});
test("date links round-trip without time zone shifts, including leap days and year boundaries",()=>{
  for(const v of ["2000-02-29","2026-12-31","2027-01-01","2028-02-29","2099-12-31"]){
    assert.equal(parseResourceDate(v),v);assert.equal(validOrdoDate(v),true);
    const calendar=new URL(calendarForDate(v),"https://isolated.test"),ordo=new URL(ordoForDate(v),"https://isolated.test");
    assert.equal(calendar.pathname,"/calendar");assert.equal(calendar.searchParams.get("view"),"monthly");assert.equal(calendar.searchParams.get("year"),v.slice(0,4));assert.equal(calendar.searchParams.get("month"),String(Number(v.slice(5,7))));assert.equal(calendar.hash,"#selected-calendar-day");assert.equal(calendar.searchParams.get("date"),v);
    assert.equal(ordo.pathname,"/ordo");assert.equal(ordo.searchParams.get("date"),v);
  }
});
test("public navigation preserves both routes and date selection follows the query, not conflicting month parameters",()=>{
  const header=source("components/registry-header.tsx"),hub=source("app/resources/page.tsx"),calendar=source("app/calendar/page.tsx"),ordo=source("app/ordo/page.tsx"),client=source("components/ordo-calendar.tsx");
  assert.equal((header.match(/href="\/resources"/g)||[]).length,2);
  assert.match(hub,/href:"\/calendar"/);assert.match(hub,/href:"\/ordo"/);
  assert.match(calendar,/const resourceDate=parseResourceDate\(query.date\)/);assert.match(calendar,/const year=resourceDate\?/);assert.match(calendar,/const month=resourceDate\?/);assert.match(calendar,/const view=resourceDate\?"monthly"/);
  assert.match(calendar,/href\(\{date:key\}\)/);assert.match(calendar,/ordoForDate\(resourceDate\)/);
  assert.match(ordo,/parseResourceDate\(\(await searchParams\).date\)/);assert.match(ordo,/initialDate=\{initialDate\?\?undefined\}/);
  assert.match(client,/calendarForDate\(selectedDate\)/);assert.match(client,/initialDate&&validOrdoDate\(initialDate\)/);
});
test("admin navigation keeps Calendar RPC and Ordo permission checks separate, including direct page access",()=>{
  const layout=source("app/admin/layout.tsx");
  assert.match(layout,/rpc\("calendar_can_edit"\)/);assert.match(layout,/fetch\("\/api\/admin\/ordo"/);assert.match(layout,/ordoAccess\?\.token===session\?\.access_token/);
  assert.match(layout,/item.href !== "\/admin\/calendar" \|\| \(calendarGrant/);assert.match(layout,/item.href!=="\/admin\/ordo" \|\| ordoStatus==="granted"/);
  assert.match(layout,/isActiveRoute\(pathname,"\/admin\/ordo"\)&&ordoStatus!=="granted"/);assert.match(layout,/abort\.abort\(\)/);
});

test("actual route functions produce the correct React elements for empty data, errors and conflicting date parameters",async()=>{
  const ts=require("typescript"),React=require("react");
  const calls=[],cache=new Map();
  const icon=()=>React.createElement("svg",{"aria-hidden":"true"});
  const icons=new Proxy({}, {get:(_,name)=>name==="__esModule"?false:icon});
  const link=({href,children,...props})=>React.createElement("a",{href,...props},children);
  const pass=({children})=>React.createElement(React.Fragment,null,children);
  const nil=()=>null;
  let outage=false;
  const mocks={
    "next/link":{__esModule:true,default:link},
    "@/components/phosphor-icons":icons,
    "@/components/calendar-filter-controls":{PublicCalendarFilters:nil},
    "@/components/registry-header":{RegistryHeader:nil},
    "@/components/registry-footer":{RegistryFooter:nil},
    "@/components/public-maintenance-gate":{PublicMaintenanceGate:pass},
    "@/components/ordo-print-trigger":{OrdoNativePrintButton:nil},
    "@/app/fonts":{ebGaramond:{className:"serif"},inter:{className:"sans"}},
    "@/lib/constants":{PARISHES:[],MINISTRIES:[]},
    "@supabase/supabase-js":{createClient:()=>({rpc:async(name,args)=>{calls.push([name,args]);return outage?{error:{}}:{data:[],error:null};}})}
  };
  function load(rel){
    if(cache.has(rel))return cache.get(rel);
    const module={exports:{}};
    const {outputText,diagnostics}=ts.transpileModule(source(rel),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,jsx:ts.JsxEmit.ReactJSX,esModuleInterop:true},reportDiagnostics:true});
    assert.equal(diagnostics.filter(d=>d.category===ts.DiagnosticCategory.Error).length,0);
    new Function("require","module","exports",outputText)(id=>{
      if(id in mocks)return mocks[id];
      if(id.endsWith(".css"))return {};
      if(id.startsWith("@/")||id.startsWith("./")){
        const base=id.startsWith("@/")?id.slice(2):path.join(path.dirname(rel),id);
        const resolved=[base+".ts",base+".tsx"].find(f=>fs.existsSync(path.join(__dirname,"..",f)));
        assert.ok(resolved,"missing "+id);return load(resolved);
      }
      return require(id);
    },module,module.exports);
    cache.set(rel,module.exports);return module.exports;
  }
  function flat(node){
    if(Array.isArray(node))return node.flatMap(flat);
    if(!React.isValidElement(node))return typeof node==="string"||typeof node==="number"?[node]:[];
    return [node,...flat(node.props.children)];
  }
  const hasLink=(nodes,href)=>nodes.some(n=>React.isValidElement(n)&&n.props.href===href);
  const words=nodes=>nodes.filter(n=>typeof n==="string"||typeof n==="number").join("");
  const keys=["NEXT_PUBLIC_SUPABASE_URL","NEXT_PUBLIC_SUPABASE_ANON_KEY"],old=Object.fromEntries(keys.map(k=>[k,process.env[k]]));
  Object.assign(process.env,{NEXT_PUBLIC_SUPABASE_URL:"https://isolated.invalid",NEXT_PUBLIC_SUPABASE_ANON_KEY:"fixture"});
  try {
    const date="2028-02-29";
    const Calendar=load("app/calendar/page.tsx").default,Ordo=load("app/ordo/page.tsx").default,Resources=load("app/resources/page.tsx").default;
    const props={searchParams:Promise.resolve({date,year:"2099",month:"12",view:"annual"})};
    const elements=flat(await Calendar(props));
    assert.deepEqual(calls,[["calendar_public_events",{p_year:2028}]]);
    assert.ok(elements.some(n=>React.isValidElement(n)&&n.props.id==="selected-calendar-day"));
    assert.match(words(elements),/0 activities matching your filters/);assert.ok(hasLink(elements,"/ordo?date=2028-02-29"));assert.match(words(elements),/February 2028/);
    outage=true;
    const unavailable=flat(await Calendar(props));
    assert.match(words(unavailable),/Activities temporarily unavailable/);assert.ok(hasLink(unavailable,"/ordo?date=2028-02-29"));
    const ordo=flat(await Ordo(props));
    assert.ok(ordo.some(n=>React.isValidElement(n)&&n.type.name==="OrdoCalendar"&&n.props.initialDate===date&&n.key===date));
    const hub=flat(Resources());
    assert.match(words(hub),/Calendar of Activities/);assert.ok(hasLink(hub,"/calendar"));assert.ok(hasLink(hub,"/ordo"));assert.match(words(hub),/not an official published Ordo/);
  } finally {for(const k of keys){if(old[k]===undefined)delete process.env[k];else process.env[k]=old[k];}}
});
