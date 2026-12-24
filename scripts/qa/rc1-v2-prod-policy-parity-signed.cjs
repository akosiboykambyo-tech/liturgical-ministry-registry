const assert=require("node:assert/strict");
const fs=require("node:fs");
const path=require("node:path");
const Module=require("node:module");
const ts=require("typescript");
const {randomUUID,createHash}=require("node:crypto");
const {spawnSync}=require("node:child_process");
const {NextRequest}=require("next/server");
const env=Object.fromEntries(fs.readFileSync(process.env.RC1_LOCAL_ENV,"utf8").split(/\r?\n/).filter(s=>/^[A-Z_]+=/u.test(s)).map(s=>{const i=s.indexOf("=");return[s.slice(0,i),s.slice(i+1).replace(/^["']|["']$/g,"")]}));
assert.equal(process.env.CI,"true");
assert.match(env.API_URL||"",/^http:\/\/(127\.0\.0\.1|localhost):\d+$/);
const db=new URL(env.DB_URL);
assert.ok(["127.0.0.1","localhost"].includes(db.hostname));
assert.equal(db.pathname,"/postgres");
assert.ok(env.ANON_KEY&&env.SERVICE_ROLE_KEY);
function sql(q){
 const p=spawnSync("psql",["-X","-At","-v","ON_ERROR_STOP=1","-h",db.hostname,"-p",db.port,"-U",decodeURIComponent(db.username),"-d","postgres","-c",q],{encoding:"utf8",env:{...process.env,PGPASSWORD:decodeURIComponent(db.password)}});
 assert.equal(p.status,0,"Local metadata assertion failed");return p.stdout.trim();
}
assert.equal(sql("select marker from registry_private.v2_disposable_fixture"),"synthetic-rc1-v2");
const root=path.resolve(__dirname,"../.."),cache=new Map();
function load(file){
 const full=path.resolve(root,file);
 if(cache.has(full))return cache.get(full).exports;
 const m=new Module(full,module);m.filename=full;m.paths=module.paths;cache.set(full,m);
 m.require=request=>request.startsWith("@/")?load(request.slice(2)+".ts"):request.startsWith(".")?load(path.relative(root,path.resolve(path.dirname(full),request+".ts"))):require(request);
 m._compile(ts.transpileModule(fs.readFileSync(full,"utf8"),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2020,esModuleInterop:true}}).outputText,full);
 return m.exports;
}
Object.assign(process.env,{LMR_V2_DISPOSABLE:"true",NEXT_PUBLIC_SUPABASE_URL:env.API_URL,NEXT_PUBLIC_SUPABASE_ANON_KEY:env.ANON_KEY,SUPABASE_SERVICE_ROLE_KEY:env.SERVICE_ROLE_KEY});
async function api(endpoint,method,body,token=env.ANON_KEY){
 const r=await fetch(env.API_URL+endpoint,{method,headers:{apikey:env.ANON_KEY,authorization:"Bearer "+token,"content-type":"application/json"},body:JSON.stringify(body),signal:AbortSignal.timeout(30000)});
 return {status:r.status,ok:r.ok,data:await r.json()};
}
async function user(name){
 const email="v2-parity-"+name+"@local.invalid",password="SyntheticOnlyApp!7a";
 const s=await api("/auth/v1/signup","POST",{email,password});
 assert.ok(s.ok&&s.data.user?.id);
 const r=await api("/auth/v1/token?grant_type=password","POST",{email,password});
 assert.ok(r.ok&&r.data.access_token);assert.match(s.data.user.id,/^[a-f0-9-]{36}$/i);return {id:s.data.user.id,token:r.data.access_token};
}


async function main(){
 const [admin,former,ordinary]=await Promise.all(["active","former","ordinary"].map(user));
 sql("insert into registry_private.registration_administrators(user_id,active) values ('"+admin.id+"',true)");
 const query=(u,t)=>api("/rest/v1/"+t+"?select=id&limit=1","GET",undefined,u?.token||env.ANON_KEY);
 // Real GET before repair proves reconstructed unconditional and legacy-email RLS.
 const prior=await query(ordinary,"import_batches");assert.ok(prior.ok&&prior.data.length===1);
 const priorAudit=await query(former,"audit_logs");assert.ok(priorAudit.ok&&priorAudit.data.length===1);
 console.log("PASS PARITY REPRODUCTION: synthetic unconditional import read and former-email audit access");
 const before=sql("select concat((select count(*) from public.import_batches),':',(select count(*) from public.audit_logs),':',(select count(*) from public.duplicate_flags))");
 const pathToSql=process.env.RC1_POLICY_REPAIR_SQL;
 assert.ok(pathToSql&&fs.existsSync(pathToSql));
 const r=spawnSync("psql",["-X","-v","ON_ERROR_STOP=1","-h",db.hostname,"-p",db.port,"-U",decodeURIComponent(db.username),"-d","postgres","-f",pathToSql],{encoding:"utf8",env:{...process.env,PGPASSWORD:decodeURIComponent(db.password)}});
 assert.equal(r.status,0,r.stderr);
 assert.equal(sql("select concat((select count(*) from public.import_batches),':',(select count(*) from public.audit_logs),':',(select count(*) from public.duplicate_flags))"),before);
 sql("NOTIFY pgrst, 'reload schema'");
 for(const table of ["import_batches","audit_logs","duplicate_flags"]){
  const allowed=await query(admin,table);assert.ok(allowed.ok,table+" active administrator read: "+allowed.status);
  for(const u of [former,ordinary]){const denied=await query(u,table);assert.ok(denied.ok&&Array.isArray(denied.data)&&denied.data.length===0,table+" row leak");}
  const anonymous=await query(null,table);assert.equal(anonymous.ok,false,table+" anonymous grant");assert.equal(anonymous.data.code,"42501");
 }
 const created=await api("/rest/v1/rpc/registry_submit_registration_v2","POST",{p_request_id:randomUUID(),p_data:{first_name:"ParityUniqueSynthetic",last_name:"AuditProofOnly",parish:"QA parish",service_year:2026,ministries:["Mother Butler Guild"],notes:null}},admin.token);
 assert.ok(created.ok,created.data?.code);assert.equal(created.data.status,"created");
 assert.equal(sql("select count(*)>0 from public.audit_logs where member_id='"+created.data.member_id+"'"),"t");
 sql("update registry_private.registration_administrators set active=false,revoked_at=now() where user_id='"+admin.id+"'");
 for(const table of ["import_batches","audit_logs","duplicate_flags"]){const denied=await query(admin,table);assert.ok(denied.ok&&denied.data.length===0);}
 console.log("PASS PRODUCTION POLICY PARITY: source rows unchanged, live-grant reads only, anonymous/ordinary/former/revoked denial, trusted registration still audited");
}
main().catch(e=>{console.error(e);process.exitCode=1});
