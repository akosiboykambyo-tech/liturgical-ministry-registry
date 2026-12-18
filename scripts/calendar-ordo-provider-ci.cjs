"use strict";
// Run only on the protected-purpose GitHub-hosted QA runner. No cloud credentials,
// no project link, no remote migrations, and no external routes are used.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const {spawn, spawnSync} = require("node:child_process");
const {randomUUID} = require("node:crypto");
const {createClient} = require("@supabase/supabase-js");
const feed = require("../lib/ordo-feed.ts");
const calendar = require("../lib/annual-calendar.ts");
const root = path.resolve(__dirname, "..");
const sleep = ms => new Promise(r=>setTimeout(r, ms));
const groups=[];
const pass = s => {groups.push(s);console.log("PASS "+s)};
const branch="refs/heads/validation/calendar-ordo-20261218";
const check = (v, label) => assert.ok(v,label);
const required = (k,v)=>{check(typeof v==="string"&&v.length>0,k+" absent");return v};
check(process.env.GITHUB_ACTIONS==="true" && process.env.GITHUB_REF===branch,"CI-only branch boundary");
check(!process.env.SUPABASE_ACCESS_TOKEN && !process.env.SUPABASE_DB_URL,"cloud credentials prohibited");
const temp=fs.realpathSync(required("RUNNER_TEMP",process.env.RUNNER_TEMP));
const dir=fs.realpathSync(required("QA_SUPABASE_DIR",process.env.QA_SUPABASE_DIR));
check(path.dirname(dir)===temp && path.basename(dir).startsWith("lmr-cal-ordo-"),"invalid temporary project root");
check(!fs.existsSync(path.join(dir,"supabase/.temp/project-ref")),"linked provider prohibited");
const status=JSON.parse(fs.readFileSync(path.join(dir,"status.json"),"utf8"));
const local=(k,protocol,port)=>{const u=new URL(required(k,status[k]));check(u.protocol===protocol&&["localhost","127.0.0.1"].includes(u.hostname)&&u.port===String(port),k+" not runner-local");return u.toString()};
const api=local("API_URL","http:",54321).replace(/\/$/,"");
const db=local("DB_URL","postgresql:",54322);
const anonymous=required("ANON_KEY",status.ANON_KEY),service=required("SERVICE_ROLE_KEY",status.SERVICE_ROLE_KEY);
for(const secret of [anonymous,service,db,new URL(db).password]) if(secret) console.log("::add-mask::"+secret);
const opts={auth:{persistSession:false,autoRefreshToken:false,detectSessionInUrl:false},global:{fetch:(input,init)=>{const u=new URL(typeof input==="string"?input:input.url??input.href);check(u.origin===new URL(api).origin,"external provider request prohibited");return fetch(input,init)}}};
const client=key=>createClient(api,key,opts);
const admin=client(service),anon=client(anonymous);
const psqlArgs=["--no-psqlrc","--tuples-only","--no-align","--quiet","--set","ON_ERROR_STOP=1","--dbname",db];
const sqlLit=s=>"'"+String(s).replace(/'/g,"''")+"'";
function sql(query){const r=spawnSync("psql",psqlArgs,{input:query,encoding:"utf8",timeout:30000});if(r.error||r.status!==0)throw new Error("Local SQL statement failed: "+String(r.stderr??"").slice(0,450));return r.stdout.trim()}
function file(relative){check(path.resolve(root,relative).startsWith(root+path.sep),"invalid path");const r=spawnSync("psql",[...psqlArgs,"--file",path.join(root,relative)],{encoding:"utf8",timeout:120000});if(r.error||r.status!==0)throw new Error("Local SQL file failed: "+relative+" "+String(r.stderr??"").slice(0,450))}
const successful=(r,label)=>{check(!r.error,label+" error: "+(r.error?.code??""));return r.data};
const denied=(r,label)=>{check(r.error,label+" expected denial");};
const fixture=(language,variant,text)=>({...feed.blankOrdoEntry("2028-02-29",language),variant,celebration:"Synthetic CI Ordo",season:"Lent",rank:"Weekday",color:"violet",first_reference:"QA fixture 1",first_text:text,psalm_reference:"QA fixture 2",psalm_response:"Synthetic response",gospel_reference:"QA fixture 3",gospel_text:"Synthetic text only",source:"CI synthetic data"});
const event={...calendar.toEventInput({...calendar.initialFields("2028-02-29"),title:"Synthetic CI Activity",category:"Formation",status:"published",internal_notes:"CI PRIVATE MARKER"}),reviewed_conflicts:[],acknowledge:false};
let next;
const nextBase="http://127.0.0.1:3100";
async function route(method,relative,token,body){check(relative.startsWith("/api/"),"invalid local endpoint");const r=await fetch(nextBase+relative,{method,headers:{...(token?{Authorization:"Bearer "+token}:{}),...(body?{"Content-Type":"application/json"}:{})},...(body?{body:JSON.stringify(body)}:{}),signal:AbortSignal.timeout(20000)});const data=await r.json();return {status:r.status,data}}
async function waitForRoute(){for(let i=0;i<100;i++){if(next.exitCode!==null)throw Error("Next local server exited");try{const r=await route("GET","/api/ordo?date=2028-02-29");if(r.status===200)return}catch{}await sleep(500)}throw Error("Local Next route did not become ready")}
function session(tag,uid,update,hold){const p=spawn("psql",psqlArgs,{env:{...process.env,PGAPPNAME:tag},stdio:["pipe","pipe","pipe"]});let out="",err="";p.stdout.on("data",d=>out+=d);p.stderr.on("data",d=>err+=d);const promise=new Promise((resolve,reject)=>{p.on("error",reject);p.on("close",code=>code===0?resolve(out):reject(Error("Concurrent local SQL failed: "+err.slice(0,200))))});const claims=sqlLit(JSON.stringify({sub:uid,role:"authenticated",is_anonymous:false}));p.stdin.end("BEGIN; SET LOCAL ROLE authenticated; SET LOCAL request.jwt.claims = "+claims+"; SELECT public.calendar_save_batch("+sqlLit(JSON.stringify([update]))+"::jsonb,false,false); "+(hold?"SELECT pg_sleep(12); ":"")+"COMMIT;\n");return {p,promise}}
const reportFrom=output=>JSON.parse(output.split("\n").find(line=>line.startsWith("{")));
async function until(fn,ms){const end=Date.now()+ms;while(Date.now()<end){if(fn())return true;await sleep(100)}return false}
async function main(){
 check(sql("select count(*) from auth.users")==="0","fresh provider already contains users");
 check(sql("select (to_regclass('public.ordo_feed_entries') is null and to_regclass('public.calendar_events') is null)") === "t","fresh provider contains target tables");
 file("docs/sql/registration-admin-allowlist.PROPOSAL.sql");
 file("docs/sql/annual-calendar-production-standalone.REVIEW-ONLY.sql");
 file("docs/sql/ordo-feed-candidate.sql");
 file("tests/ordo-feed-db.sql");
 check(sql("select count(*) from registry_parishes")==="52"&&sql("select count(*) from registry_ministries")==="6","canonical directory seed counts");
 check(sql("select count(*) from ordo_feed_entries")==="0","rollback-only test leaked fixtures");
 sql("notify pgrst,'reload schema';");
 pass("Exact Registry permission, Calendar and Ordo SQL install and inherited rollback-only SQL test on disposable Supabase");
 const accounts={};
 for(const name of ["calendar","ordo","both","neither","nonRegistry"]){const email=name+"."+randomUUID()+"@example.invalid",password="CI!"+randomUUID()+"Ab9";const created=successful(await admin.auth.admin.createUser({email,password,email_confirm:true}),"synthetic user creation");const a=client(anonymous);const logged=successful(await a.auth.signInWithPassword({email,password}),"actual Auth login");check(logged.session?.access_token,"missing real signed access token");accounts[name]={id:created.user.id,token:logged.session.access_token,client:a};console.log("::add-mask::"+logged.session.access_token)}
 for(const n of ["calendar","ordo","both","neither"])sql("insert into registry_private.registration_administrators(user_id,active) values("+sqlLit(accounts[n].id)+",true)");
 for(const n of ["calendar","both","nonRegistry"])sql("insert into calendar_private.editors(user_id) values("+sqlLit(accounts[n].id)+")");
 for(const [name,expected] of Object.entries({calendar:true,ordo:false,both:true,neither:false,nonRegistry:false})){
   assert.equal(successful(await accounts[name].client.rpc("calendar_can_edit"),"Calendar role "+name),expected);
 }
 denied(await anon.rpc("calendar_can_edit"),"anonymous editor probe");
 denied(await accounts.ordo.client.rpc("calendar_save_batch",{p_events:[event],p_preview:false,p_import:false}),"Ordo-only Calendar save");
 denied(await accounts.ordo.client.from("calendar_events").select("*"),"private Calendar table");
 pass("Actual Supabase Auth signed sessions, real PostgREST Calendar role matrix and denied direct access");
 const c=accounts.calendar.client,b=accounts.both.client;
 const saved=successful(await c.rpc("calendar_save_batch",{p_events:[event],p_preview:false,p_import:false}),"Calendar save");check(saved.committed,"Calendar save not committed");
 const events=successful(await anon.rpc("calendar_public_events",{p_year:2028}),"public Calendar events");check(events.length===1&&!JSON.stringify(events).includes("CI PRIVATE MARKER"),"public projection");
 const id=events[0].id;
 pass("Calendar authenticated save and guest projection redacts internal notes");
 // Independent PostgreSQL sessions contend on the same expected revision.
 const update={...event,id,expected_revision:1,title:"CI concurrent A"};
 const a=session("lmr_cal_qa_first",accounts.calendar.id,update,true);
 let second;
 try{
   check(await until(()=>sql("select exists(select 1 from pg_stat_activity where application_name='lmr_cal_qa_first' and wait_event='PgSleep')")==="t",8000),"first transaction never held lock");
   second=session("lmr_cal_qa_second",accounts.both.id,{...update,title:"CI concurrent B"},false);
   check(await until(()=>sql("select exists(select 1 from pg_stat_activity where application_name='lmr_cal_qa_second' and wait_event_type='Lock')")==="t",7000),"second independent transaction did not block");
   const [x,y]=await Promise.all([a.promise,second.promise]);assert.equal(reportFrom(x).committed,true);assert.equal(reportFrom(y).committed,false);
 }finally{if(a.p.exitCode===null)a.p.kill();if(second?.p.exitCode===null)second.p.kill();await Promise.allSettled([a.promise,...(second?[second.promise]:[])])}
 assert.equal(sql("select revision from calendar_events where id="+sqlLit(id)),"2");
 pass("Independent PostgreSQL connections observed actual lock wait; optimistic stale transaction rejected");
 const calBefore=sql("select md5(jsonb_agg(to_jsonb(e) order by id)::text) from calendar_events e");
 // Exercise actual Next route on runner-local stack and real signed tokens.
 next=spawn(process.execPath,[path.join(root,"node_modules/next/dist/bin/next"),"dev","--hostname","127.0.0.1","--port","3100"],{cwd:root,env:{...process.env,NEXT_PUBLIC_SUPABASE_URL:api,NEXT_PUBLIC_SUPABASE_ANON_KEY:anonymous,SUPABASE_SERVICE_ROLE_KEY:service,ORDO_ADMIN_USER_IDS:accounts.ordo.id+","+accounts.both.id,NEXT_TELEMETRY_DISABLED:"1"},stdio:["ignore","ignore","inherit"]});
 await waitForRoute();
 for(const [name,expected] of Object.entries({calendar:403,ordo:200,both:200,neither:403,nonRegistry:403}))assert.equal((await route("GET","/api/admin/ordo",accounts[name].token)).status,expected);
 assert.equal((await route("GET","/api/admin/ordo")).status,401);
 assert.equal((await route("GET","/api/admin/ordo","invalid-token")).status,401);
 const rows=[fixture("en","day","Exact English\nSecond line"),fixture("tl","day","Eksaktong Filipino — ñ á\nIkalawang linya"),fixture("en","vigil","Distinct vigil"),fixture("tl","vigil","Natatanging vigil")];
 assert.equal((await route("POST","/api/admin/ordo",accounts.calendar.token,rows)).status,403);
 for(const n of ["ordo","both","calendar","neither"]){denied(await accounts[n].client.from("ordo_feed_entries").insert(rows[0]),"direct insert "+n);denied(await accounts[n].client.from("ordo_feed_entries").select("updated_by"),"private column "+n)}
 denied(await anon.from("ordo_feed_entries").select("updated_by"),"anon private column");
 denied(await anon.from("ordo_feed_entries").insert(rows[0]),"anon direct insert");
 assert.deepEqual(await route("POST","/api/admin/ordo",accounts.ordo.token,rows),{status:200,data:{saved:4}});
 const nextRows=[{...rows[0],first_text:"Updated English\nExact line"}];
 assert.deepEqual(await route("POST","/api/admin/ordo",accounts.both.token,nextRows),{status:200,data:{saved:1}});
 const visible=await route("GET","/api/ordo?date=2028-02-29");assert.equal(visible.status,200);assert.equal(visible.data.entries.length,4);
 assert.equal(visible.data.entries.find(x=>x.variant==="day"&&x.language==="en").first_text,nextRows[0].first_text);
 assert.equal(visible.data.entries.find(x=>x.variant==="day"&&x.language==="tl").first_text,rows[1].first_text);
 check(!visible.data.entries.some(x=>"updated_by" in x||"updated_at" in x),"private fields exposed");
 assert.deepEqual((await route("GET","/api/ordo?month=2028-02")).data.dates,["2028-02-29"]);
 assert.equal((await route("GET","/api/ordo?date=2028-02-30")).status,400);
 pass("Actual Next HTTP routes, signed Auth tokens, independent Ordo grants, real bilingual upsert/read, metadata redaction and date projection");
 const initial=sql("select md5(jsonb_agg(to_jsonb(e) order by date,variant,language)::text) from ordo_feed_entries e");
 assert.equal((await route("POST","/api/admin/ordo",accounts.ordo.token,[fixture("en","new","Valid first"),{...fixture("tl","bad","Invalid second"),language:"xx"}])).status,422);
 const direct=[{...fixture("en","new","Valid first"),updated_at:new Date().toISOString(),updated_by:accounts.ordo.id},{...fixture("tl","invalid","Invalid second"),language:"xx",updated_at:new Date().toISOString(),updated_by:accounts.ordo.id}];
 denied(await admin.from("ordo_feed_entries").upsert(direct,{onConflict:"date,variant,language"}),"real provider atomic invalid upsert");
 assert.equal(sql("select md5(jsonb_agg(to_jsonb(e) order by date,variant,language)::text) from ordo_feed_entries e"),initial);
 assert.equal(sql("select md5(jsonb_agg(to_jsonb(e) order by id)::text) from calendar_events e"),calBefore);
 pass("Invalid batch rejected by API and actual provider transaction; no orphan write and Calendar rows unchanged");
 sql("update calendar_private.editors set revoked_at=now() where user_id="+sqlLit(accounts.calendar.id));
 assert.equal(successful(await c.rpc("calendar_can_edit"),"revocation probe"),false);
 denied(await c.rpc("calendar_save_batch",{p_events:[event],p_preview:false,p_import:false}),"revoked Calendar editor");
 pass("Calendar editor revocation denies write with previously issued signed token");
 console.log("TOTAL "+groups.length+" executed provider check groups PASS");
}
main().catch(e=>{console.error("Provider validation FAILED:",e.message);process.exitCode=1}).finally(()=>{if(next&&next.exitCode===null)next.kill("SIGTERM")});
