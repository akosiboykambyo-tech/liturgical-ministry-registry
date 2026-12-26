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
const {GET,POST}=load("app/api/admin/staff-access/route.ts");
const {GET:finance}=load("app/api/financial-stewardship/access/route.ts");
async function api(endpoint,method,body,token=env.ANON_KEY){
 const r=await fetch(env.API_URL+endpoint,{method,headers:{apikey:env.ANON_KEY,authorization:"Bearer "+token,"content-type":"application/json"},body:JSON.stringify(body),signal:AbortSignal.timeout(30000)});
 return {status:r.status,ok:r.ok,data:await r.json()};
}
async function user(name){
 const email="v2-launch-"+name+"@local.invalid",password="SyntheticOnlyApp!7a";
 const s=await api("/auth/v1/signup","POST",{email,password});
 assert.ok(s.ok&&s.data.user?.id);
 const r=await api("/auth/v1/token?grant_type=password","POST",{email,password});
 assert.ok(r.ok&&r.data.access_token);assert.match(s.data.user.id,/^[a-f0-9-]{36}$/i);return {id:s.data.user.id,token:r.data.access_token,session:r.data};
}

async function main(){
 const [a,d,b,c,oldR,oldC,oldU]=await Promise.all(["registry","cowl","curia","ordinary","former-registry","former-cowl","former-curia"].map(user));
 sql("update registry_private.registration_administrators set active=false,revoked_at=now() where active");
 sql("update registry_private.identity_reviewer_grants set active=false,revoked_at=now(),revoked_by='"+a.id+"' where active");
 for(const table of ["v2_evidence_custodian_grants","v2_legacy_supervisor_grants","v2_batch_supervisor_grants"])
   sql("update registry_private."+table+" set active=false,revoked_at=now() where active");
 sql("insert into registry_private.registration_administrators(user_id,active) values ('"+oldR.id+"',true)");
 const grant=(u,role)=>sql("with g as (insert into public.fs_staff_grants(user_id,role_code,granted_by,authorization_reference) values ('"+u.id+"','"+role+"','"+oldR.id+"','Synthetic previous grant only') returning id) select id from g");
 const oldCg=grant(oldC,"cowl_financial_workspace_viewer"),oldUg=grant(oldU,"curia_financial_workspace_viewer");
 const req=(u,route="/api/admin/staff-access")=>new NextRequest("http://localhost"+route,{headers:u?{authorization:"Bearer "+u.token}:{}});
 const preflight=(x,y,z)=>JSON.parse(sql("select registry_private.v2_launch_binding_preflight('"+x+"','"+y+"','"+z+"')"));
 const bindingSql=(x,y,z,reference)=>"select registry_private.v2_bind_launch_staff('"+x+"','"+y+"','"+z+"','"+reference+"')";
 const bind=(x,y,z,reference="Synthetic three-account transfer fixture")=>JSON.parse(sql(bindingSql(x,y,z,reference)));
 const transferSql=(r,cg,ug,x,y,z,reference="Synthetic three-account transfer fixture")=>"select registry_private.v2_reassign_launch_staff_fixture('"+r+"','"+cg+"','"+ug+"','"+x+"','"+y+"','"+z+"','"+oldR.id+"','"+reference+"')";
 const deny=(query,pattern)=>{
  const p=spawnSync("psql",["-X","-At","-v","ON_ERROR_STOP=1","-h",db.hostname,"-p",db.port,"-U",decodeURIComponent(db.username),"-d","postgres","-c",query],{encoding:"utf8",env:{...process.env,PGPASSWORD:decodeURIComponent(db.password)}});
  assert.notEqual(p.status,0);assert.match(p.stderr,pattern);
 };
 assert.equal((await GET(req(a))).status,403);
 assert.equal(preflight(a.id,d.id,b.id).registry_grants_match,false);
 assert.equal(preflight(a.id,d.id,b.id).finance_grants_match,false);
 deny(bindingSql(a.id,d.id,b.id,"Synthetic three-account transfer fixture"),/Approved accounts or grants do not match/);
 deny(transferSql(oldR.id,oldUg,oldCg,a.id,d.id,b.id),/Verified previous grants/);
 deny(transferSql(oldR.id,oldCg,oldUg,a.id,a.id,b.id),/Proposed accounts/);
 sql("insert into public.fs_staff_grants(user_id,role_code,granted_by,granted_at,authorization_reference) values ('"+c.id+"','cowl_financial_workspace_viewer','"+oldR.id+"',now()+interval '1 day','Synthetic future grant drift')");
 deny(transferSql(oldR.id,oldCg,oldUg,a.id,d.id,b.id),/Verified previous grants/);
 sql("update public.fs_staff_grants set revoked_at=now(),revoked_by='"+oldR.id+"' where user_id='"+c.id+"'");
 assert.equal(sql("select count(*) from registry_private.v2_launch_staff_appointments"),"0");
 assert.equal(sql("select count(*) from registry_private.v2_launch_transfer_events"),"0");
 assert.equal((await finance(req(oldC,"/api/financial-stewardship/access?workspace=all"))).status,200);
 assert.equal((await finance(req(oldU,"/api/financial-stewardship/access?workspace=all"))).status,200);
 const legacyAdmin=await api("/rest/v1/rpc/registration_is_admin","POST",{},oldR.token);
 assert.equal(legacyAdmin.data,true);
 assert.equal(JSON.parse(sql(transferSql(oldR.id,oldCg,oldUg,a.id,d.id,b.id))).status,"reassigned_and_bound");
 assert.ok(Object.values(preflight(a.id,d.id,b.id)).every(v=>v===true));
 assert.equal(bind(a.id,d.id,b.id).status,"already_bound");
 deny(bindingSql(a.id,d.id,b.id,"Different synthetic appointment reference"),/Existing appointment reference differs/);
 deny(transferSql(oldR.id,oldCg,oldUg,a.id,d.id,b.id),/initial binding already exists/);
 assert.equal(sql("select count(*) from registry_private.v2_launch_transfer_events"),"1");
 assert.equal(sql("select count(*) from public.fs_staff_grants where id in ('"+oldCg+"','"+oldUg+"') and revoked_at is not null"),"2");
 assert.equal(sql("select count(*) from registry_private.registration_administrators where user_id='"+oldR.id+"' and not active and revoked_at is not null"),"1");
 assert.equal((await api("/rest/v1/rpc/registration_is_admin","POST",{},oldR.token)).data,false);
 assert.equal((await api("/rest/v1/rpc/registration_is_admin","POST",{},a.token)).data,true);
 assert.equal((await finance(req(oldC,"/api/financial-stewardship/access?workspace=all"))).status,403);
 assert.equal((await finance(req(oldU,"/api/financial-stewardship/access?workspace=all"))).status,403);
 assert.equal(sql("select has_function_privilege('authenticated','registry_private.v2_reassign_launch_staff_fixture(uuid,uuid,uuid,uuid,uuid,uuid,uuid,text)','EXECUTE') OR has_function_privilege('service_role','registry_private.v2_reassign_launch_staff_fixture(uuid,uuid,uuid,uuid,uuid,uuid,uuid,text)','EXECUTE') OR has_function_privilege('anon','registry_private.v2_reassign_launch_staff_fixture(uuid,uuid,uuid,uuid,uuid,uuid,uuid,text)','EXECUTE')"),"f");
 console.log("PASS STAFF TRANSFER: existing grants preserved as revoked history, atomic three-account reassignment and binding, prior JWTs denied, mismatches and replay rejected");
 const result=await GET(req(a));assert.equal(result.status,200);const body=await result.json();
 assert.equal(body.users.length,3);assert.equal(body.mutationsEnabled,false);assert.equal(body.currentUserId,a.id);
 for(const [u,role] of [[a,"registry_administrator"],[d,"cowl_financial_workspace_viewer"],[b,"curia_financial_workspace_viewer"]]){
   assert.deepEqual(body.users.find(x=>x.id===u.id).roles.map(x=>x.roleCode),[role]);
 }
 for(const u of [d,b,c])assert.equal((await GET(req(u))).status,403);
 assert.equal((await GET(req(null))).status,401);
 process.env.STAFF_ACCESS_MUTATIONS_ENABLED="true";assert.equal((await POST()).status,403);
 const all="/api/financial-stewardship/access?workspace=all";
 assert.equal((await finance(req(a,all))).status,403,"Registry account has no finance access");
 assert.equal((await finance(req(c,all))).status,403);
 for(const [u,allowed,denied] of [[d,"cowl","curia"],[b,"curia","cowl"]]){
   const response=await finance(req(u,all));assert.equal(response.status,200);
   const data=await response.json();assert.ok(data.access[allowed].length>0);assert.equal(data.access[denied].length,0);
   assert.equal(data.registryAdmin,false);
   const r=await api("/rest/v1/rpc/registry_submit_registration_v2","POST",{p_request_id:randomUUID(),p_data:{first_name:"Unauthorized",last_name:"Fixture",parish:"San Bartolome Parish",ministries:["Mother Butler Guild"],service_year:2026,notes:null}},u.token);
   assert.equal(r.ok,false);assert.equal(r.data.code,"42501");
 }

 // Gate 3: real signed role matrix against populated core schema and trusted RPCs.
 const core=["members","member_ministries","import_batches"];
 const create={p_request_id:randomUUID(),p_data:{first_name:"LaunchGateThreeSynthetic",last_name:"RoleMatrixProof",parish:"QA parish",ministries:["Mother Butler Guild"],service_year:2026,notes:null}};
 const created=await api("/rest/v1/rpc/registry_submit_registration_v2","POST",create,a.token);
 assert.equal(created.ok,true);assert.equal(created.data.status,"created");
 const mid=created.data.member_id;assert.match(mid,/^[0-9a-f-]{36}$/i);
 const duplicate=await api("/rest/v1/rpc/registry_submit_registration_v2","POST",{...create,p_request_id:randomUUID()},a.token);
 assert.equal(duplicate.ok,true);assert.equal(duplicate.data.status,"review_required");
 const caseId=duplicate.data.case_id;
 const before=sql("select concat((select count(*) from public.members),':',(select count(*) from public.member_ministries),':',(select count(*) from public.audit_logs),':',(select count(*) from registry_private.identity_review_cases))");
 for(const table of core){
  const get=u=>api("/rest/v1/"+table+"?select=id&limit=1","GET",undefined,u?.token||env.ANON_KEY);
  const allowed=await get(a);assert.ok(allowed.ok&&allowed.data.length===1,table+" Registry read");
  for(const u of [d,b,c,oldR,oldC,oldU]){
   const denied=await get(u);assert.ok((denied.ok&&Array.isArray(denied.data)&&denied.data.length===0)||(!denied.ok&&denied.data.code==="42501"),table+" non-Registry read leak");
  }
  const anonymous=await get(null);assert.ok((anonymous.ok&&Array.isArray(anonymous.data)&&anonymous.data.length===0)||(!anonymous.ok&&anonymous.data.code==="42501"),table+" anonymous read leak");
 }
 for(const u of [a,d,b,c,oldR,oldC,oldU]){
  for(const [method,payload] of [["PATCH",{notes:"Unauthorized direct write"}],["DELETE",undefined]]){
   const denied=await api("/rest/v1/members?id=eq."+mid,method,payload,u.token);
   assert.equal(denied.ok,false);assert.equal(denied.data.code,"42501");
  }
 }
 for(const u of [d,b,c,oldR,oldC,oldU]){
  for(const [name,params] of [
   ["registry_get_identity_subject_v2",{p_member_id:mid}],
   ["registry_get_identity_review_v2",{p_case_id:caseId}],
   ["registry_submit_registration_v2",{...create,p_request_id:randomUUID()}],
   ["registry_admin_member_write_v1",{p_action:"save",p_data:{member_id:mid,notes:"Denied role matrix"}}]
  ]){
    const denied=await api("/rest/v1/rpc/"+name,"POST",params,u.token);
    assert.equal(denied.ok,false,name);assert.equal(denied.data.code,"42501",name);
  }
 }
 const terminal=await api("/rest/v1/rpc/registry_resolve_identity_review_v2","POST",{p_request_id:randomUUID(),p_case_id:caseId,p_expected_version:duplicate.data.version,p_decision:"hold",p_target_candidate_id:null,p_reason:"No independent reviewer appointed"},a.token);
 assert.equal(terminal.ok,false);assert.equal(terminal.data.code,"42501");
 assert.equal(sql("select concat((select count(*) from public.members),':',(select count(*) from public.member_ministries),':',(select count(*) from public.audit_logs),':',(select count(*) from registry_private.identity_review_cases))"),before);
 const malformed=await api("/rest/v1/rpc/registry_get_identity_review_v2","POST",{p_case_id:caseId},"invalid-jwt");
 assert.equal(malformed.status,401);
 for(const [u,workspace] of [[d,"curia"],[b,"cowl"],[a,"cowl"],[a,"curia"]]){
  assert.equal((await finance(req(u,"/api/financial-stewardship/access?workspace="+workspace+"&section=inventory"))).status,403);
 }
 console.log("PASS GATE 3 CORE MATRIX: populated Registry reads, direct mutation denial, trusted intake, duplicate hold without reviewer, cross-workspace and former JWT denials, unchanged denied-write counts");


 // Gate 3 operational module slice: exact published v3 and v2 attachment
 // routines + staging-reviewed certificate allocator; representative dependent
 // table and candidate Storage policies, NOT full Production parity.
 const {createClient}=require("@supabase/supabase-js");
 const opts={auth:{persistSession:false,autoRefreshToken:false}};
 const svc=createClient(env.API_URL,env.SERVICE_ROLE_KEY,opts);
 const storageFor=u=>createClient(env.API_URL,env.ANON_KEY,{...opts,global:{headers:{Authorization:"Bearer "+u.token}}}).storage.from("member-documents");
 const createdBucket=await svc.storage.createBucket("member-documents",{public:false,fileSizeLimit:5*1024*1024,allowedMimeTypes:["application/pdf","image/jpeg","image/png"]});
 assert.ifError(createdBucket.error);
 const am=sql("select id from public.member_ministries where member_id='"+mid+"'");
 assert.match(am,/^[0-9a-f-]{36}$/i);
 const today=sql("select (now() at time zone 'Asia/Manila')::date");
 const priorDay=sql("select ((now() at time zone 'Asia/Manila')::date-1)::text");
 const priorExpiry=sql("select (date '"+priorDay+"'+interval '1 year')::date");
 const expiry=sql("select (date '"+today+"'+interval '1 year')::date");
 const verify={p_member_id:mid,p_membership_ids:[am],p_status:"New",p_effective_date:priorDay,p_reason:"Synthetic documented earlier ministry approval"};
 const rpc=(u,name,args)=>api("/rest/v1/rpc/"+name,"POST",args,u?.token||env.ANON_KEY);
 const alloc={p_registry_id:created.data.uid,p_member_ministry_id:am};
 const missing=await rpc(a,"registry_verify_ministries_v3",verify);
 assert.equal(missing.data.code,"22023","No verification without private letter");
 const pendingCert=await api("/rest/v1/rpc/allocate_certificate_issuance","POST",alloc,env.SERVICE_ROLE_KEY);
 assert.equal(pendingCert.data.code,"22023","Pending assignment cannot receive a certificate");
 const object="attachments/"+randomUUID()+".pdf";
 const bytes=Buffer.from("%PDF-1.4\n% disposable synthetic recommendation evidence only\n%%EOF\n");
 const digest=x=>createHash("sha256").update(x).digest("hex");
 const uploaded=await storageFor(a).upload(object,bytes,{upsert:false,contentType:"application/pdf"});
 assert.ifError(uploaded.error);
 const attach={p_assignment_ids:[am],p_document_path:object};
 for(const u of [d,b,c,oldR,oldC,oldU]){
  const denied=await rpc(u,"registry_attach_ministry_letters_v2",attach);
  assert.equal(denied.data.code,"42501");
  assert.equal((await rpc(u,"registry_verify_ministries_v3",verify)).data.code,"42501");
  const noRead=await storageFor(u).download(object);
  assert.ok(noRead.error,"Private letter read leaked");
  const noUpload=await storageFor(u).upload("attachments/"+randomUUID()+".pdf",bytes,{upsert:false,contentType:"application/pdf"});
  assert.ok(noUpload.error,"Non-Registry document upload allowed");
 }
 const anonymous=await fetch(env.API_URL+"/storage/v1/object/public/member-documents/"+object);
 assert.equal(anonymous.ok,false);
 const linked=await rpc(a,"registry_attach_ministry_letters_v2",attach);
 assert.ok(linked.ok);assert.equal(linked.data.count,1);
 assert.equal(sql("select status||':'||coalesce(expiration_date::text,'null') from public.member_ministries where id='"+am+"'"),"Pending Verification:null");
 assert.equal((await rpc(a,"registry_attach_ministry_letters_v2",attach)).data.code,"22023");
 const replaced=await storageFor(a).upload(object,Buffer.from("replacement"),{upsert:true,contentType:"application/pdf"});
 assert.ok(replaced.error,"Registry must not overwrite private evidence");
 await storageFor(a).remove([object]); // API may report zero affected rows as success.
 const still=await storageFor(a).download(object);
 assert.ifError(still.error);assert.equal(digest(Buffer.from(await still.data.arrayBuffer())),digest(bytes));
 const signedUrl=await storageFor(a).createSignedUrl(object,300);
 assert.ifError(signedUrl.error);assert.ok(signedUrl.data?.signedUrl);
 const approved=await rpc(a,"registry_verify_ministries_v3",verify);
 assert.ok(approved.ok,"v3 approval "+approved.data?.code);assert.equal(approved.data.expires_on,priorExpiry);
 assert.equal(approved.data.effective_on,priorDay);
 assert.equal(sql("select status||':'||start_date::text||':'||expiration_date::text from public.member_ministries where id='"+am+"'"),"New:"+priorDay+":"+priorExpiry);
 for(const u of [a,d,b,c,oldR,oldC,oldU]){
  const denied=await rpc(u,"allocate_certificate_issuance",alloc);
  assert.equal(denied.ok,false);assert.equal(denied.data.code,"42501");
 }
 const firstCert=await api("/rest/v1/rpc/allocate_certificate_issuance","POST",alloc,env.SERVICE_ROLE_KEY);
 assert.ok(firstCert.ok);assert.equal(firstCert.data[0].issuance_number,1);
 const secondCert=await api("/rest/v1/rpc/allocate_certificate_issuance","POST",alloc,env.SERVICE_ROLE_KEY);
 assert.ok(secondCert.ok);assert.equal(secondCert.data[0].issuance_number,2);
 assert.equal(secondCert.data[0].reprint_suffix,"-R2");
 const renew=await rpc(a,"registry_verify_ministries_v3",{...verify,p_status:"Renewed",p_effective_date:today,p_reason:null});
 assert.ok(renew.ok,"v3 renewal "+renew.data?.code);assert.equal(renew.data.expires_on,expiry);
 assert.equal(sql("select status||':'||start_date::text||':'||renewal_date::text||':'||expiration_date::text from public.member_ministries where id='"+am+"'"),"Renewed:"+priorDay+":"+today+":"+expiry);
 assert.equal(sql("select count(*) from public.certificate_downloads where member_ministry_id='"+am+"' and download_count=2"),"1");
 assert.equal(sql("select count(*) from public.audit_logs where member_id='"+mid+"' and admin_action in ('MINISTRY_VERIFICATION_BACKDATED','MINISTRY_VERIFICATION_APPROVED')"),"2");
 for(const u of [d,b,c,oldR,oldC,oldU]){
  const history=await api("/rest/v1/certificate_downloads?select=id&limit=1","GET",undefined,u.token);
  assert.ok(history.ok&&history.data.length===0,"Certificate history leaked");
 }
 console.log("PASS GATE 3 MODULES: real signed private attachment, no overwrite/delete, v3 backdated verification and renewal, certificate pending denial and service-only issuance, no cross-role history or letter access");

 // Annual validity must hold with the very same transferred Registry/Finance
 // staff, core write restrictions and signed Storage authorization as above.
 const boundary=await rpc(a,"registry_submit_registration_v2",{p_request_id:randomUUID(),p_data:{first_name:"AnnualBoundarySynthetic",last_name:"GateFiveProof",parish:"QA parish",ministries:["Mother Butler Guild"],service_year:2026,notes:null}});
 assert.ok(boundary.ok&&boundary.data.status==="created");
 const bm=boundary.data.member_id,ba=sql("select id from public.member_ministries where member_id='"+bm+"'");
 assert.match(ba,/^[a-f0-9-]{36}$/i);
 const boundaryObject="attachments/"+randomUUID()+".pdf";
 assert.ifError((await storageFor(a).upload(boundaryObject,bytes,{upsert:false,contentType:"application/pdf"})).error);
 assert.ok((await rpc(a,"registry_attach_ministry_letters_v2",{p_assignment_ids:[ba],p_document_path:boundaryObject})).ok);
 const anniversary=sql("select (date '"+today+"'-interval '1 year')::date");
 const v=await rpc(a,"registry_verify_ministries_v3",{p_member_id:bm,p_membership_ids:[ba],p_status:"New",p_effective_date:anniversary,p_reason:"Synthetic documented annual boundary approval"});
 assert.ok(v.ok,v.data?.code);assert.equal(v.data.expires_on,today);
 process.env.VERIFICATION_RATE_LIMIT_SECRET="local-combined-annual-fixture-only";
 const {POST:issue}=load("app/api/certificates/issue/route.ts");
 // This direct handler invocation is not behind Vercel's trusted IP proxy.
 // Verify the production no-IP fail-closed path before using the existing
 // development-only fallback in the verified disposable stack.
 const previousNodeEnv=process.env.NODE_ENV;
 const requestIssue=(uid,id)=>new NextRequest("http://localhost/api/certificates/issue",{method:"POST",headers:{"content-type":"application/json"},body:JSON.stringify({registryId:uid,memberMinistryId:id})});
 process.env.NODE_ENV="production";
 assert.equal((await issue(requestIssue(boundary.data.uid,ba))).status,503);
 process.env.NODE_ENV="development";
 const boundaryIssue=await issue(requestIssue(boundary.data.uid,ba));assert.equal(boundaryIssue.status,200);assert.equal((await boundaryIssue.json()).issuanceNumber,1);
 assert.equal((await issue(requestIssue(boundary.data.uid,am))).status,422);
 const batch=randomUUID(),batchPath="batch-renewals/"+batch+"/recommendation-letter.pdf";
 const args={p_batch_id:batch,p_parish:"QA parish",p_ministry:"Mother Butler Guild",p_document_url:batchPath,p_renewal_date:today,p_next_renewal_date:expiry,p_membership_ids:[ba],p_notes:"Synthetic signed batch renewal"};
 const historyBefore=sql("select count(*) from public.recommendation_renewal_batches");
 assert.equal((await rpc(a,"process_recommendation_renewal_batch",args)).data.code,"22023");
 assert.ifError((await storageFor(a).upload(batchPath,bytes,{upsert:false,contentType:"application/pdf"})).error);
 const deniedActors=[d,b,c,oldR,oldC,oldU];
 for(const u of deniedActors){
  assert.equal((await rpc(u,"process_recommendation_renewal_batch",args)).data.code,"42501");
  assert.ok((await storageFor(u).download(batchPath)).error);
 }
 const wrongDate={...args,p_renewal_date:sql("select date '"+anniversary+"'-1"),p_next_renewal_date:sql("select (date '"+anniversary+"'-1+interval '1 year')::date")};
 assert.equal((await rpc(a,"process_recommendation_renewal_batch",wrongDate)).data.code,"22023");
 assert.equal(sql("select count(*) from public.recommendation_renewal_batches"),historyBefore);
 const renewalResult=await rpc(a,"process_recommendation_renewal_batch",args);assert.ok(renewalResult.ok,renewalResult.data?.code);assert.equal(renewalResult.data,batch);
 assert.equal(sql("select status||':'||renewal_date::text||':'||expiration_date::text from public.member_ministries where id='"+ba+"'"),"Renewed:"+today+":"+expiry);
 assert.equal(sql("select count(*) from public.recommendation_renewal_memberships where batch_id='"+batch+"' and member_ministry_id='"+ba+"'"),"1");
 assert.equal((await rpc(a,"process_recommendation_renewal_batch",args)).data.code,"22023");
 for(const t of ["recommendation_renewal_batches","recommendation_renewal_memberships"]){
  const visible=await api("/rest/v1/"+t+"?select=id","GET",undefined,a.token);assert.ok(visible.ok&&visible.data.length>0);
  for(const u of deniedActors){const r=await api("/rest/v1/"+t+"?select=id","GET",undefined,u.token);assert.ok(r.ok&&r.data.length===0);}
  for(const token of [a.token,env.SERVICE_ROLE_KEY]){
   const r=await api("/rest/v1/"+t+"?id=eq."+batch,"DELETE",undefined,token);assert.equal(r.data.code,"42501");
  }
 }
 assert.ok((await storageFor(a).upload(batchPath,Buffer.from("replacement"),{upsert:true,contentType:"application/pdf"})).error);
 await storageFor(a).remove([batchPath]);
 const preserved=await storageFor(a).download(batchPath);assert.ifError(preserved.error);assert.equal(digest(Buffer.from(await preserved.data.arrayBuffer())),digest(bytes));
 const badPath=await storageFor(a).upload("batch-renewals/"+randomUUID()+"/not-a-letter.pdf",bytes,{upsert:false,contentType:"application/pdf"});assert.ok(badPath.error);
 assert.equal((await issue(requestIssue(boundary.data.uid,ba))).status,200);
 if(previousNodeEnv===undefined)delete process.env.NODE_ENV;else process.env.NODE_ENV=previousNodeEnv;
 console.log("PASS INTEGRATED ANNUAL: inclusive boundary via actual issuer, exact signed renewal, former staff denied, history and uploaded bytes preserved");

 // Actual public handlers, local REST only; deliberately disable email notifications.
 const originalFetch=global.fetch,previousResend=process.env.RESEND_API_KEY,previousFrom=process.env.RESEND_FROM_EMAIL;
 delete process.env.RESEND_API_KEY;delete process.env.RESEND_FROM_EMAIL;
 global.fetch=(input,init)=>{
  const target=new URL(typeof input==="string"||input instanceof URL?input:input.url);
  if(target.origin!==new URL(env.API_URL).origin)throw Error("Unexpected nonlocal public dependency QA request");
  return originalFetch(input,init);
 };
 try{
  const {POST:report}=load("app/api/report/route.ts"),{POST:correction}=load("app/api/name-correction/route.ts"),{GET:design}=load("app/api/verify/certificate-design/route.ts");
  const post=(url,body)=>new NextRequest("http://localhost"+url,{method:"POST",headers:{"content-type":"application/json"},body:JSON.stringify(body)});
  const reportData={reportKind:"authenticity",subject:"Synthetic QA",details:"Synthetic public report, never production.",reporterName:"Synthetic QA",reporterEmail:"qa@example.invalid",memberId:bm,registryId:boundary.data.uid};
  const correctionData={memberId:bm,registryId:boundary.data.uid,correctedName:"Synthetic Proposed Name",requesterEmail:"qa@example.invalid",supportingDetails:"Synthetic request, not an approval."};
  const beforeMember=sql("select to_jsonb(m)::text from public.members m where id='"+bm+"'");
  const beforeAssignments=sql("select jsonb_agg(to_jsonb(mm) order by id)::text from public.member_ministries mm where member_id='"+bm+"'");
  const r=await report(post("/api/report",reportData));assert.equal(r.status,200);const rr=await r.json();assert.equal(rr.ok,true);assert.match(rr.reference,/^LMR-\d{4}-[A-F0-9]{8}$/);assert.ok(!JSON.stringify(rr).includes("qa@example.invalid"));
  const c=await correction(post("/api/name-correction",correctionData));assert.equal(c.status,200);const cr=await c.json();assert.equal(cr.ok,true);assert.equal(cr.emailSent,false);
  assert.equal(sql("select count(*) from public.public_reports where member_id='"+bm+"' and status='pending'"),"1");
  assert.equal(sql("select count(*) from public.name_correction_requests where member_id='"+bm+"' and status='pending' and email_status='not_configured'"),"1");
  const count=sql("select concat((select count(*) from public.public_reports),':',(select count(*) from public.name_correction_requests))");
  assert.equal((await correction(post("/api/name-correction",{...correctionData,registryId:created.data.uid}))).status,404);
  assert.equal((await correction(post("/api/name-correction",{...correctionData,requesterEmail:"invalid"}))).status,400);
  assert.equal((await report(post("/api/report",{...reportData,reportKind:"invalid"}))).status,400);
  assert.equal((await report(post("/api/report",{...reportData,website:"bot"}))).status,200);
  assert.equal((await correction(post("/api/name-correction",{...correctionData,website:"bot"}))).status,200);
  assert.equal(sql("select concat((select count(*) from public.public_reports),':',(select count(*) from public.name_correction_requests))"),count);
  assert.equal(sql("select to_jsonb(m)::text from public.members m where id='"+bm+"'"),beforeMember);
  assert.equal(sql("select jsonb_agg(to_jsonb(mm) order by id)::text from public.member_ministries mm where member_id='"+bm+"'"),beforeAssignments);
  for(const t of ["public_reports","name_correction_requests"]){
   for(const u of [null,a,...deniedActors]){
    const result=await api("/rest/v1/"+t+"?select=id","GET",undefined,u?.token||env.ANON_KEY);assert.equal(result.ok,false);assert.equal(result.data.code,"42501");
   }
   assert.equal((await api("/rest/v1/"+t+"?member_id=eq."+bm,"DELETE",undefined,env.SERVICE_ROLE_KEY)).data.code,"42501");
  }
  const publicDesign=await design();assert.equal(publicDesign.status,200);const pub=await publicDesign.json();
  assert.equal(pub.template.paper_size,"letter");assert.equal(pub.template.orientation,"landscape");
  assert.ok(!JSON.stringify(pub).includes("DO-NOT-PUBLISH-SYNTHETIC"));assert.equal(pub.template.elements[0].text,"QA ONLY");
  for(const u of [null,...deniedActors]){
   const settings=await api("/rest/v1/system_settings?select=key","GET",undefined,u?.token||env.ANON_KEY);assert.ok(settings.ok);assert.deepEqual(settings.data.map(x=>x.key).sort(),["public_maintenance","public_marquee"]);
  }
  const allSettings=await api("/rest/v1/system_settings?select=key","GET",undefined,a.token);assert.ok(allSettings.data.some(x=>x.key==="private_qa_only"));
  const signedInsert=(table,data,token)=>fetch(env.API_URL+"/rest/v1/"+table,{method:"POST",headers:{apikey:env.ANON_KEY,authorization:"Bearer "+token,"content-type":"application/json",prefer:"return=representation"},body:JSON.stringify(data)});
  assert.equal((await signedInsert("signatories",{name:"Synthetic Authorized Signatory",title:"QA only"},a.token)).status,201);
  for(const u of deniedActors){
   assert.equal((await signedInsert("signatories",{name:"Denied synthetic signatory"},u.token)).status,403);
   assert.equal((await signedInsert("system_settings",{key:"denied_qa",value:{}},u.token)).status,403);
  }
  const published=await api("/rest/v1/signatories?select=name","GET",undefined,env.ANON_KEY);assert.ok(published.data.some(x=>x.name==="Synthetic Authorized Signatory"));
  assert.equal(sql("select count(*) from public.signatories where name='Denied synthetic signatory'"),"0");
  assert.equal(sql("select count(*) from public.system_settings where key='denied_qa'"),"0");
  console.log("PASS INTEGRATED PUBLIC DEPENDENCIES: real report/correction persistence, no approval or remote email, service-only ledgers, settings allowlist and sanitized design, signed signatory isolation");
 } finally {
  global.fetch=originalFetch;
  if(previousResend===undefined)delete process.env.RESEND_API_KEY;else process.env.RESEND_API_KEY=previousResend;
  if(previousFrom===undefined)delete process.env.RESEND_FROM_EMAIL;else process.env.RESEND_FROM_EMAIL=previousFrom;
 }
 const browserProof=await require("./rc1-v2-browser-signed.cjs").runBrowserAcceptance({env,sql,roles:{registry:a,cowl:d,curia:b,ordinary:c,formerRegistry:oldR,formerCowl:oldC,formerCuria:oldU}});
 assert.equal(browserProof,true);
 const direct=await api("/rest/v1/v2_launch_staff_appointments","POST",{registry_actor:c.id,cowl_actor:d.id,curia_actor:b.id},a.token);assert.equal(direct.ok,false);
 sql("insert into registry_private.registration_administrators(user_id,active) values ('"+c.id+"',true)");
 assert.equal((await GET(req(a))).status,403,"Unexpected administrator must fail closed");
 sql("update registry_private.registration_administrators set active=false,revoked_at=now() where user_id='"+c.id+"'");
 sql("update public.fs_staff_grants set revoked_at=now(),revoked_by='"+a.id+"' where user_id='"+b.id+"'");
 assert.equal((await GET(req(a))).status,403);
 assert.equal((await finance(req(b,all))).status,403);
 process.env.LMR_V2_DISPOSABLE="false";assert.equal((await GET(req(a))).status,503);
 console.log("PASS STAFF LAUNCH: three separate accounts, Registry-only and isolated read-only finance, no mutation path, drift and revocation fail closed");
}
main().catch(e=>{console.error(e);process.exitCode=1});
