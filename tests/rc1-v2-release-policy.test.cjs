const test=require("node:test"),assert=require("node:assert/strict"),fs=require("node:fs"),path=require("node:path"),Module=require("node:module"),ts=require("typescript");
const root=path.resolve(__dirname,"..");
const src=path.join(root,"lib/registry-v2-release-policy.ts");
const m=new Module(src,module);m.filename=src;m.paths=module.paths;
m._compile(ts.transpileModule(fs.readFileSync(src,"utf8"),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2020}}).outputText,src);
const {resolveRegistryReleaseMode,verifyRegistryReleaseMode,matchesRegistryReleaseStatus}=m.exports;
const target="a".repeat(64),catalog="b".repeat(64),artifact="c".repeat(64),application="d".repeat(40);
const origin="https://aaaaaaaaaaaaaaaaaaaa.supabase.co";
const config={url:origin,expectedOrigin:origin,publicMode:"restricted",serverMode:"restricted",targetFingerprint:target,deployedApplicationSha:application};
const mode=resolveRegistryReleaseMode(config);
const status={contract_version:"rc1-restricted-v1",phase:"active",compatible:true,activated:true,target_fingerprint:target,catalog_fingerprint:catalog,artifact_sha256:artifact,application_sha:application,approved_application_shas:[application]};
test("disabled default; disposable flag never enables remote URL",()=>{
 assert.equal(resolveRegistryReleaseMode({}).kind,"disabled");
 assert.equal(resolveRegistryReleaseMode({url:origin,localFlag:"true"}).kind,"disabled");
 assert.equal(resolveRegistryReleaseMode({url:"http://127.0.0.1:54321",localFlag:"true"}).kind,"local");
 assert.equal(resolveRegistryReleaseMode({url:"http://localhost:54321",localFlag:"true",publicMode:"restricted"}).kind,"disabled");
});
test("restricted mode requires exact origin, dual flags and runtime deployment SHA",()=>{
 assert.equal(mode.kind,"restricted");
 for(const patch of [{publicMode:""},{serverMode:""},{serverMode:"true"},{url:origin+"/rest/v1"},{url:origin+"?wrong=1"},{url:"https://bbbbbbbbbbbbbbbbbbbb.supabase.co"},{expectedOrigin:"https://not-supabase.invalid"},{targetFingerprint:""},{deployedApplicationSha:""},{deployedApplicationSha:"main"}]){
  assert.equal(resolveRegistryReleaseMode({...config,...patch}).kind,"disabled",JSON.stringify(patch));
 }
});
test("no status probe or credential use on invalid configuration",async()=>{
 let calls=0;
 assert.equal(await verifyRegistryReleaseMode(resolveRegistryReleaseMode({...config,url:origin+"/bad"}),async()=>{calls++;return status;}),false);
 assert.equal(calls,0);
 assert.equal(await verifyRegistryReleaseMode({kind:"local",url:"http://127.0.0.1:54321"},async()=>{calls++;return status;}),true);
 assert.equal(calls,0);
});
test("every required status field is checked; failure and prepared/frozen deny",async()=>{
 assert.equal(matchesRegistryReleaseStatus(mode,status),true);
 assert.equal(await verifyRegistryReleaseMode(mode,async()=>status),true);
 for(const patch of [{phase:"prepared"},{phase:"frozen"},{compatible:false},{activated:false},{activated:"true"},{contract_version:"old"},{target_fingerprint:"0".repeat(64)},{approved_application_shas:[]},{approved_application_shas:undefined},{approved_application_shas:application},{approved_application_shas:["0".repeat(40)]}]){
  assert.equal(matchesRegistryReleaseStatus(mode,{...status,...patch}),false,JSON.stringify(patch));
 }
 assert.equal(await verifyRegistryReleaseMode(mode,async()=>null),false);
 assert.equal(await verifyRegistryReleaseMode(mode,async()=>{throw Error("timeout");}),false);
});
test("a second deployment and a rollback both work once approved, with no setting to change",()=>{
 const next="e".repeat(40),deployed=resolveRegistryReleaseMode({...config,deployedApplicationSha:next});
 assert.equal(matchesRegistryReleaseStatus(deployed,status),false,"an unapproved deployment stays closed");
 const both={...status,application_sha:next,approved_application_shas:[next,application]};
 assert.equal(matchesRegistryReleaseStatus(deployed,both),true);
 assert.equal(matchesRegistryReleaseStatus(mode,both),true,"the previous version can be rolled back to");
 assert.equal(matchesRegistryReleaseStatus(deployed,{...both,approved_application_shas:[application]}),false,"a withdrawn version is closed");
});
test("both server routes and browser RPC use readiness fence; no legacy fallback",()=>{
 const read=p=>fs.readFileSync(path.join(root,p),"utf8");
 for(const p of ["app/api/admin/registry-v2/manifest/route.ts","app/api/admin/staff-access/route.ts"]){
  const r=read(p);assert.match(r,/registryV2ServerMode\(\)/);assert.match(r,/registryV2ServerReady\(mode\)/);
  assert.ok(r.indexOf("registryV2ServerReady(mode)")<r.indexOf(p.includes("manifest")?'rpc("registry_issue_application_csv_manifest_v2"':'rpc("staff_access_launch_roster_v1"'));
 }
 const route=read("app/api/admin/registry-v2/readiness/route.ts");assert.match(route,/auth\.getUser\(token\)/);assert.match(route,/rpc\("registration_is_admin"\)/);assert.match(route,/private, no-store/);
 const client=read("lib/registry-v2-client.ts");assert.match(client,/remoteReleaseIntent \|\|/);
 assert.ok(client.indexOf('fetch("/api/admin/registry-v2/readiness"')<client.indexOf(".rpc(name, args)"));
 assert.match(client,/No legacy operation was attempted/);assert.doesNotMatch(client,/SUPABASE_SERVICE_ROLE_KEY/);
});
