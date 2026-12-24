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
const {POST}=load("app/api/admin/registry-v2/manifest/route.ts");
async function api(endpoint,method,body,token=env.ANON_KEY){
 const r=await fetch(env.API_URL+endpoint,{method,headers:{apikey:env.ANON_KEY,authorization:"Bearer "+token,"content-type":"application/json"},body:JSON.stringify(body),signal:AbortSignal.timeout(30000)});
 return {status:r.status,ok:r.ok,data:await r.json()};
}
async function user(name){
 const email="v2-app-"+name+"@local.invalid",password="SyntheticOnlyApp!7a";
 const s=await api("/auth/v1/signup","POST",{email,password});
 assert.ok(s.ok&&s.data.user?.id);
 const r=await api("/auth/v1/token?grant_type=password","POST",{email,password});
 assert.ok(r.ok&&r.data.access_token);assert.match(s.data.user.id,/^[a-f0-9-]{36}$/i);return {id:s.data.user.id,token:r.data.access_token};
}
async function upload(u,bytes,year=2026,name="LMR roster.csv"){
 const headers={"content-type":"text/csv","x-lmr-file-name":encodeURIComponent(name),"x-lmr-service-year":String(year)};
 if(u)headers.authorization="Bearer "+u.token;
 const r=await POST(new NextRequest("http://localhost/api/admin/registry-v2/manifest",{method:"POST",headers,body:bytes}));
 return {status:r.status,data:await r.json()};
}
async function main(){
 const [a,b,c]=await Promise.all(["owner","other-admin","ordinary"].map(user));
 for(const x of [a,b])sql("insert into registry_private.registration_administrators(user_id,active) values ('"+x.id+"',true)");
 const bytes=Buffer.from('First Name,Last Name,Parish,Ministry\r\nApplicationSigned,FixtureOnly,St. Clare of Assissi Parish,"MBG; MLC"\r\nApplicationSigned,FixtureOnly,St. Clare of Assissi Parish,MLM\r\n\r\nInvalid,FixtureOnly,San Bartolome Parish,Lector\r\n',"utf8");
 const before=sql("select count(*) from registry_private.v2_csv_manifests");
 assert.equal((await upload(null,bytes)).status,401);
 assert.equal((await upload(c,bytes)).status,403);
 assert.equal(sql("select count(*) from registry_private.v2_csv_manifests"),before);
 assert.equal((await upload(a,Buffer.from("wrong,header\n1,2"))).status,400);
 assert.equal((await upload(a,bytes,1900)).status,400);
 const direct=await api("/rest/v1/rpc/registry_issue_application_csv_manifest_v2","POST",{p_actor:a.id,p_file_name:"fake.csv",p_bytes_hex:"00",p_rows:[]},a.token);
 assert.equal(direct.ok,false);assert.equal(direct.data.code,"42501");
 const r=await upload(a,bytes);assert.equal(r.status,200);assert.equal(r.data.row_count,4);
 const id=r.data.manifest_id;assert.match(id,/^[a-f0-9-]{36}$/i);
 assert.equal(sql("select file_sha256 from registry_private.v2_csv_manifests where id='"+id+"'"),createHash("sha256").update(bytes).digest("hex"));
 assert.equal(sql("select parser_version from registry_private.v2_csv_manifests where id='"+id+"'"),"lmr-application-csv-v1");
 assert.deepEqual((await upload(a,bytes)).data,r.data);
 assert.equal((await upload(b,bytes)).status,403);
 assert.equal((await upload(a,bytes,2027)).status,422);
 const list=await api("/rest/v1/rpc/registry_list_owned_manifests_v2","POST",{},a.token);assert.ok(list.ok);assert.ok(list.data.some(x=>x.manifest_id===id));
 const foreign=await api("/rest/v1/rpc/registry_list_owned_manifests_v2","POST",{},b.token);assert.ok(foreign.ok);assert.ok(!foreign.data.some(x=>x.manifest_id===id));
 const chunk=await api("/rest/v1/rpc/registry_submit_manifest_chunk_v2","POST",{p_request_id:randomUUID(),p_manifest_id:id,p_row_numbers:[1,2,3,4]},a.token);
 assert.ok(chunk.ok,chunk.data.code);assert.equal(chunk.data.summary.status,"completed");
 assert.deepEqual(chunk.data.rows.map(x=>x.outcome.status),["created","review_required","rejected","rejected"]);
 const memberId=chunk.data.rows[0].outcome.member_id;assert.match(memberId,/^[a-f0-9-]{36}$/i);
 assert.equal(sql("select count(*) from public.member_ministries where member_id='"+memberId+"'"),"2");
 assert.equal(sql("select parish from public.members where id='"+memberId+"'"),"St. Clare of Assisi Parish");
 console.log("PASS APPLICATION CSV: genuine JWT, current template, server byte hash and parser version, no raw issuer access, foreign-owner denial, four durable source outcomes");
 process.env.LMR_V2_DISPOSABLE="false";
 assert.equal((await upload(a,bytes)).status,503);
 console.log("PASS APPLICATION FENCE: disabled route rejects without issuing manifests");
}
main().catch(e=>{console.error(e);process.exitCode=1});
