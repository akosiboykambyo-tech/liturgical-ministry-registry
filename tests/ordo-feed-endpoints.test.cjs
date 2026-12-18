// Unit-execute actual route code using a fake Auth and data client; no network/database.
const test=require("node:test"),assert=require("node:assert/strict"),fs=require("node:fs"),path=require("node:path"),ts=require("typescript");
const feed=require("../lib/ordo-feed.ts");
const allowed="00000000-0000-4000-8000-000000000001",denied="00000000-0000-4000-8000-000000000002";
const fixture=(variant="day",language="en")=>({...feed.blankOrdoEntry("2027-01-01",language),variant,celebration:"Synthetic test",season:"Ordinary Time",color:"green",rank:"Weekday",first_reference:"Test 1",psalm_reference:"Test 2",gospel_reference:"Test 3",source:"Internal test"});
const routeSource=(file)=>ts.transpileModule(fs.readFileSync(path.join(__dirname,"..",file),"utf8"),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022}}).outputText;
function loadRoute(file,overrides){
  const module={exports:{}};
  const modules={"next/server":{NextResponse:{json:Response.json.bind(Response)}},"@/lib/ordo-feed":feed,...overrides};
  new Function("require","module","exports",routeSource(file))(id=>{if(!(id in modules))throw Error("Unexpected import "+id);return modules[id];},module,module.exports);
  return module.exports;
}
function simulate({identity=allowed,authError=false,writeError=false}={}){
  const writes=[],created=[];
  const client=(url,key)=>{
    created.push(key);
    if(key==="anon-test") return {auth:{getUser:async(token)=>token==="valid"&&!authError?
      {data:{user:{id:identity,user_metadata:{admin:true}}},error:null}:{data:{user:null},error:{}}}};
    if(key==="service-test")return {from:(table)=>({upsert:async(rows,opts)=>{writes.push({table,rows,opts});return {error:writeError?{}:null};}})};
    throw Error("Unexpected key");
  };
  const {GET,POST}=loadRoute("app/api/admin/ordo/route.ts",{"@supabase/supabase-js":{createClient:client}});
  return {GET,POST,writes,created};
}
function req(data,token="valid",custom={}){
  return new Request("https://isolated.test/api/admin/ordo",{
    method:"POST",headers:{"Content-Type":"application/json",...(token?{Authorization:"Bearer "+token}:{}),...custom},
    body:typeof data==="string"?data:JSON.stringify(data)});
}
test("POST route authenticates and authorizes before creating the write client; invalid batches never write",async()=>{
  const env={NEXT_PUBLIC_SUPABASE_URL:"https://isolated.test",NEXT_PUBLIC_SUPABASE_ANON_KEY:"anon-test",
    SUPABASE_SERVICE_ROLE_KEY:"service-test",ORDO_ADMIN_USER_IDS:allowed};
  const original=Object.fromEntries(Object.keys(env).map(k=>[k,process.env[k]]));
  Object.assign(process.env,env);
  try {
    let x=simulate();
    assert.equal((await x.POST(req([fixture()],null))).status,401);
    assert.equal(x.created.length,0);
    x=simulate({authError:true});assert.equal((await x.POST(req([fixture()]))).status,401);assert.deepEqual(x.created,["anon-test"]);
    x=simulate({identity:denied});assert.equal((await x.POST(req([fixture()]))).status,403);assert.equal(x.writes.length,0);
    x=simulate();assert.equal((await x.POST(req([fixture(),fixture()]))).status,422);assert.equal(x.writes.length,0);
    x=simulate();assert.equal((await x.POST(req("broken"))).status,400);assert.equal(x.writes.length,0);
    x=simulate();assert.equal((await x.POST(req([fixture()],"valid",{"Content-Length":String(feed.ORDO_MAX_REQUEST_BYTES+1)}))).status,413);assert.equal(x.writes.length,0);
    x=simulate();assert.equal((await x.POST(req("x".repeat(feed.ORDO_MAX_REQUEST_BYTES+1)))).status,413);assert.equal(x.writes.length,0);
    x=simulate();assert.equal((await x.POST(req([fixture()],"valid",{"Content-Type":"text/plain"}))).status,415);assert.equal(x.writes.length,0);
    delete process.env.ORDO_ADMIN_USER_IDS;
    x=simulate();assert.equal((await x.POST(req([fixture()]))).status,503);assert.equal(x.created.length,0);
    process.env.ORDO_ADMIN_USER_IDS=allowed;
    x=simulate();let response=await x.POST(req([fixture(),fixture("vigil","tl")]));
    assert.equal(response.status,200);assert.equal((await response.json()).saved,2);
    assert.equal(x.writes.length,1);assert.equal(x.writes[0].table,"ordo_feed_entries");
    assert.equal(x.writes[0].opts.onConflict,"date,variant,language");assert.ok(x.writes[0].rows.every(r=>r.updated_by===allowed));
    x=simulate({writeError:true});assert.equal((await x.POST(req([fixture()]))).status,503);
  } finally {
    for(const [k,v] of Object.entries(original)){if(v===undefined)delete process.env[k];else process.env[k]=v;}
  }
});
test("public GET distinguishes valid date/month, invalid input and outage, without caching",async()=>{
  const calls=[];
  const {GET}=loadRoute("app/api/ordo/route.ts",{"@/lib/ordo-feed-server":{
    getOrdoDay:async(date)=>{calls.push(date);if(date==="2027-01-02")throw Error("outage");return [fixture()];},
    getOrdoMonth:async(month)=>{calls.push(month);return ["2027-01-01"];}}});
  const request=query=>({nextUrl:new URL("https://isolated.test/api/ordo"+query)});
  for(const query of ["","?date=2027-02-30","?month=2027-13","?date=2027-01-01&month=2027-01"])assert.equal((await GET(request(query))).status,400);
  assert.equal(calls.length,0);
  const day=await GET(request("?date=2027-01-01"));assert.equal(day.status,200);assert.equal(day.headers.get("Cache-Control"),"no-store");
  assert.deepEqual((await day.json()).entries,[fixture()]);
  const month=await GET(request("?month=2027-01"));assert.deepEqual((await month.json()).dates,["2027-01-01"]);
  assert.equal((await GET(request("?date=2027-01-02"))).status,503);
});

test("Ordo admin permission probe is independent, session-based and never makes service-role clients or writes",async()=>{
  const env={NEXT_PUBLIC_SUPABASE_URL:"https://isolated.test",NEXT_PUBLIC_SUPABASE_ANON_KEY:"anon-test",SUPABASE_SERVICE_ROLE_KEY:"service-test",ORDO_ADMIN_USER_IDS:allowed};
  const original=Object.fromEntries(Object.keys(env).map(k=>[k,process.env[k]]));Object.assign(process.env,env);
  const request=(token)=>new Request("https://isolated.test/api/admin/ordo",{headers:token?{Authorization:"Bearer "+token}:{}});
  try {
    let x=simulate(),r=await x.GET(request("valid"));
    assert.equal(r.status,200);assert.deepEqual(await r.json(),{canPublish:true});assert.equal(r.headers.get("Cache-Control"),"no-store");
    assert.deepEqual(x.created,["anon-test"]);assert.deepEqual(x.writes,[]);
    x=simulate({identity:denied});assert.equal((await x.GET(request("valid"))).status,403);assert.deepEqual(x.created,["anon-test"]);
    x=simulate({authError:true});assert.equal((await x.GET(request("valid"))).status,401);assert.deepEqual(x.created,["anon-test"]);
    x=simulate();assert.equal((await x.GET(request(null))).status,401);assert.deepEqual(x.created,[]);
    delete process.env.ORDO_ADMIN_USER_IDS;
    x=simulate();assert.equal((await x.GET(request("valid"))).status,503);assert.deepEqual(x.created,[]);
  } finally {for(const [k,v] of Object.entries(original)){if(v===undefined)delete process.env[k];else process.env[k]=v;}}
});
