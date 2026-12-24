// Run exclusively inside the atomic, genuinely signed, migrated loopback stack.
const assert=require("node:assert/strict"),fs=require("node:fs"),path=require("node:path");
const Module=require("node:module"),ts=require("typescript"),{randomUUID}=require("node:crypto"),{NextRequest}=require("next/server");
const {performance}=require("node:perf_hooks");
async function run({root,env,sql,registry,ordinary,service,selected,rpc,log}){
 assert.equal(process.env.CI,"true");
 assert.match(env.API_URL,/^http:\/\/(127\.0\.0\.1|localhost):\d+$/);
 assert.equal(sql("select marker from registry_private.v2_disposable_fixture"),"synthetic-rc1-v2");
 assert.equal(sql("select phase from registry_private.v2_release_state"),"active");
 assert.equal(sql("select count(*) from public.members"),"25001"); // 25k legacy + atomic creation
 const samples={readiness:[],single:[],chunk:[],resume:[],mixed:[],manifest_ms:null,elapsed_ms:null};
 const target={readiness_p95_ms:2000,readiness_max_ms:8000,single_p95_ms:2000,chunk_p95_ms:20000,chunk_max_ms:30000,authenticated_statement_timeout_ms:8000};
 const round=x=>Math.round(x*100)/100;
 const quant=(v,p)=>[...v].sort((a,b)=>a-b)[Math.ceil(v.length*p)-1];
 const stats=v=>v.length?{count:v.length,p50_ms:round(quant(v,.5)),p95_ms:round(quant(v,.95)),max_ms:round(Math.max(...v))}:null;
 const artifact=()=>{fs.mkdirSync("rc1-atomic-evidence",{recursive:true});fs.writeFileSync("rc1-atomic-evidence/migrated-volume.json",JSON.stringify({fixture_members:25000,thresholds:target,samples,summary:Object.fromEntries(Object.entries(samples).filter(([,v])=>Array.isArray(v)).map(([k,v])=>[k,stats(v)])),scope:"Loopback real GoTrue/PostgREST; no remote latency or production SLA"},null,2));};
 // The production authenticated role has an 8s statement timeout. Do not
 // increase the local timeout or accept a successful but over-budget chunk.
 assert.match(sql("select array_to_string(rolconfig,',') from pg_roles where rolname='authenticated'"),/statement_timeout=8s(?:,|$)/);
 const start=performance.now();
 const timed=async(bucket,fn)=>{const t=performance.now();const v=await fn();samples[bucket].push(round(performance.now()-t));return v;};
 async function checked(client,name,args={},timeout=30000){const r=await client.rpc(name,args).abortSignal(AbortSignal.timeout(timeout));assert.ifError(r.error);return r.data;}
 const status=async()=>{const s=await checked(service,"registry_release_status_v1",{},8000);assert.equal(s.activated,true);assert.equal(s.compatible,true);return s;};
 const cache=new Map();
 function load(file){
  const full=path.resolve(root,file);if(cache.has(full))return cache.get(full).exports;
  const m=new Module(full,module);m.filename=full;m.paths=module.paths;cache.set(full,m);
  m.require=request=>request.startsWith("@/")?load(request.slice(2)+".ts"):request.startsWith(".")?load(path.relative(root,path.resolve(path.dirname(full),request+".ts"))):require(request);
  m._compile(ts.transpileModule(fs.readFileSync(full,"utf8"),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2020,esModuleInterop:true}}).outputText,full);return m.exports;
 }
 try{
  // Compare the optimized predicate with the unchanged original on the
  // diverse migrated fixture; includes Unicode, numeric and long-name edges.
  // sql() verifies psql success; NOTICE timing is preserved by the caller below.
  sql(fs.readFileSync(path.join(root,"tests/qa/rc1-native-distance-equivalence.sql"),"utf8"));
  // Same trusted application parser/route as the browser, real signed token.
  // Local transport uses the existing loopback mode; the live DB fence is active.
  Object.assign(process.env,{LMR_V2_DISPOSABLE:"true",NEXT_PUBLIC_SUPABASE_URL:env.API_URL,NEXT_PUBLIC_SUPABASE_ANON_KEY:env.ANON_KEY,SUPABASE_SERVICE_ROLE_KEY:env.SERVICE_ROLE_KEY});
  const {POST}=load("app/api/admin/registry-v2/manifest/route.ts");
  const {matchesRegistryReleaseStatus}=load("lib/registry-v2-release-policy.ts");
  const first=await status();
  // Pure remote policy tested using actual signed service response, without
  // sending a credential to any remote or placeholder origin.
  const mode={kind:"restricted",url:"https://aaaaaaaaaaaaaaaaaaaa.supabase.co",targetFingerprint:first.target_fingerprint,catalogFingerprint:first.catalog_fingerprint,artifactSha256:first.artifact_sha256,applicationSha:first.application_sha};
  assert.equal(matchesRegistryReleaseStatus(mode,first),true);
  for(let i=0;i<25;i++)await timed("readiness",status);
  const names=JSON.parse(sql("select jsonb_agg(to_jsonb(q) order by first_name,last_name) from (select distinct first_name,last_name from public.members where parish like 'Synthetic diverse parish %' order by first_name,last_name limit 100) q"));
  assert.equal(names.length,100);
  const incoming=r=>({...r,parish:"St. Clare of Assisi Parish",ministries:["Mother Butler Guild"],service_year:2026,notes:null});
  for(const r of names.filter((_,i)=>i%5===0)){
   const o=await timed("single",()=>checked(registry.client,"registry_submit_registration_v2",{p_request_id:randomUUID(),p_data:incoming(r)}));
   assert.equal(o.status,"review_required");
  }
  assert.equal(sql("select count(*) from public.members"),"25001");
  log("Migrated 25k signed readiness and diverse collision intake benchmark",{readiness:stats(samples.readiness),single:stats(samples.single)});
  const csvCell=x=>'"'+String(x).replaceAll('"','""')+'"';
  const repeated={first_name:"Zephyrindigo",last_name:"Quartzwoodfixture"};
  const rows=[...names,...Array.from({length:2900},()=>repeated)];
  const bytes=Buffer.from("First Name,Last Name,Parish,Ministry\r\n"+rows.map(r=>[r.first_name,r.last_name,"St. Clare of Assisi Parish","MBG"].map(csvCell).join(",")).join("\r\n")+"\r\n");
  const token=(await registry.client.auth.getSession()).data.session.access_token;
  const t=performance.now();
  const r=await POST(new NextRequest("http://localhost/api/admin/registry-v2/manifest",{method:"POST",headers:{authorization:"Bearer "+token,"content-type":"text/csv","x-lmr-file-name":"migrated-3000.csv","x-lmr-service-year":"2026"},body:bytes}));
  samples.manifest_ms=round(performance.now()-t);
  const manifest=await r.json();assert.equal(r.status,200,JSON.stringify(manifest));assert.equal(manifest.row_count,3000);
  const mid=manifest.manifest_id;
  assert.match(mid,/^[a-f0-9-]{36}$/);
  const bid=sql("select batch_id::text from registry_private.v2_csv_manifests where id='"+mid+"'");
  assert.match(bid,/^[a-f0-9-]{36}$/);
  let last;
  for(let i=0;i<30;i++){
   const lo=i*100+1,hi=lo+99,request=randomUUID();
   const args={p_request_id:request,p_manifest_id:mid,p_row_numbers:Array.from({length:100},(_,n)=>lo+n)};
   const submit=()=>timed("chunk",()=>checked(registry.client,"registry_submit_manifest_chunk_v2",args));
   if(i===10||i===20){
    const [out,s,roster,denied]=await Promise.all([
     submit(),timed("readiness",status),
     timed("mixed",()=>checked(registry.client,"staff_access_launch_roster_v1")),
     ordinary.client.rpc("registry_get_manifest_v2",{p_manifest_id:mid}).abortSignal(AbortSignal.timeout(8000))
    ]);
    assert.equal(s.activated,true);assert.equal(roster.users.length,3);assert.equal(denied.error?.code,"42501");last=out;
   }else last=await submit();
   assert.equal(last.rows.length,100);
   assert.deepEqual(last.rows.map(x=>x.row_number),args.p_row_numbers);
   assert.equal(last.summary.not_submitted,3000-hi);
   assert.equal(last.summary.rejected,0);
   if([4,14,29].includes(i)){
    const recovered=await timed("resume",()=>checked(registry.client,"registry_get_manifest_v2",{p_manifest_id:mid}));
    assert.equal(recovered.summary.not_submitted,3000-hi);
    assert.deepEqual(await checked(registry.client,"registry_submit_manifest_chunk_v2",args),last);
    const replay=await checked(registry.client,"registry_submit_manifest_chunk_v2",{...args,p_request_id:randomUUID()});assert.deepEqual(replay.rows,last.rows);
   }
   if((i+1)%5===0){console.log("MIGRATED VOLUME "+hi+"/3000 rows; chunk ms="+samples.chunk.at(-1));artifact();}
  }
  assert.equal(last.summary.status,"completed");assert.equal(last.summary.created,1);assert.equal(last.summary.review_required,2999);
  assert.equal(sql("select count(*) from registry_private.v2_import_rows where batch_id='"+bid+"'"),"3000");
  assert.equal(sql("select count(distinct outcome->>'case_id') from registry_private.v2_import_rows where batch_id='"+bid+"' and outcome->>'status'='review_required'"),"2999");
  assert.equal(sql("select count(*) from registry_private.v2_import_rows r join registry_private.v2_csv_manifest_rows m on m.manifest_id='"+mid+"' and m.row_number=r.row_number and m.payload_digest=r.payload_digest where r.batch_id='"+bid+"'"),"3000");
  assert.equal(sql("select count(*) from registry_private.identity_write_permits"),"0");
  assert.equal(sql("select count(*) from public.members"),"25002");
  assert.equal((await status()).activated,true);
  samples.elapsed_ms=round(performance.now()-start);
  artifact();
  console.log("MIGRATED PERFORMANCE "+JSON.stringify({readiness:stats(samples.readiness),single:stats(samples.single),chunk:stats(samples.chunk),manifest_ms:samples.manifest_ms,elapsed_ms:samples.elapsed_ms}));
  assert.ok(quant(samples.readiness,.95)<=target.readiness_p95_ms,"Readiness p95 budget not met");
  assert.ok(Math.max(...samples.readiness)<=target.readiness_max_ms,"Readiness timeout budget not met");
  assert.ok(quant(samples.single,.95)<=target.single_p95_ms,"Signed single-intake p95 budget not met");
  assert.ok(quant(samples.chunk,.95)<=target.chunk_p95_ms,"Signed chunk p95 budget not met");
  assert.ok(Math.max(...samples.chunk)<=target.chunk_max_ms,"Signed chunk maximum budget not met");
  assert.ok(Math.max(...samples.chunk)<target.authenticated_statement_timeout_ms,"Signed chunk exceeded actual authenticated statement timeout budget");
  log("Migrated full 3000-row signed workload, resume/replay, mixed authorized/denied access and explicit latency budgets",{rows:3000,chunks:30,created:1,reviewRequired:2999,readiness:stats(samples.readiness),single:stats(samples.single),chunk:stats(samples.chunk),manifestMs:samples.manifest_ms,elapsedMs:samples.elapsed_ms});
 }finally{artifact();}
}
module.exports={run};
