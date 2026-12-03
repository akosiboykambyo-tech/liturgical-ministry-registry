// Genuine local GoTrue sessions, private Storage, actual PostgREST and Next.js
// route handlers. No remote database, production account or JWT fabrication.
const assert=require("node:assert/strict");
const fs=require("node:fs");
const path=require("node:path");
const Module=require("node:module");
const ts=require("typescript");
const {randomUUID}=require("node:crypto");
const {spawnSync}=require("node:child_process");
const {createClient}=require("@supabase/supabase-js");
const {NextRequest}=require("next/server");
const env=Object.fromEntries(fs.readFileSync(process.env.VALIDITY_LOCAL_ENV,"utf8").split(/\r?\n/).filter(s=>/^[A-Z_]+=/.test(s)).map(s=>{const i=s.indexOf("=");return [s.slice(0,i),s.slice(i+1).replace(/^["']|["']$/g,"")]}));
assert.equal(process.env.CI,"true");
assert.match(env.API_URL,/^http:\/\/(127\.0\.0\.1|localhost):\d+$/);
const db=new URL(env.DB_URL);assert.ok(["127.0.0.1","localhost"].includes(db.hostname));assert.equal(db.pathname,"/postgres");
assert.ok(env.ANON_KEY&&env.SERVICE_ROLE_KEY);
const results=[];
const q=x=>"'"+String(x).replaceAll("'","''")+"'";
function sql(query,expectFail=false){
 const p=spawnSync("psql",["-X","-qAt","-v","ON_ERROR_STOP=1","-h",db.hostname,"-p",db.port,"-U",decodeURIComponent(db.username),"-d","postgres","-c",query],{encoding:"utf8",env:{...process.env,PGPASSWORD:decodeURIComponent(db.password)}});
 if(expectFail){assert.notEqual(p.status,0);return p.stderr;}
 assert.equal(p.status,0,"Local SQL assertion failed: "+p.stderr);return p.stdout.trim();
}
assert.equal(sql("select marker from registry_private.v2_disposable_fixture"),"synthetic-rc1-v2");
const service=createClient(env.API_URL,env.SERVICE_ROLE_KEY,{auth:{persistSession:false,autoRefreshToken:false}});
let browserClient;
Object.assign(process.env,{NEXT_PUBLIC_SUPABASE_URL:env.API_URL,NEXT_PUBLIC_SUPABASE_ANON_KEY:env.ANON_KEY,SUPABASE_SERVICE_ROLE_KEY:env.SERVICE_ROLE_KEY,VERIFICATION_RATE_LIMIT_SECRET:"synthetic-local-validity-qa-only",NEXT_PUBLIC_SECURE_MINISTRY_VERIFICATION:"enabled",NODE_ENV:"development"});
const root=path.resolve(__dirname,".."),cache=new Map();
function load(file){
 const full=path.resolve(root,file);if(cache.has(full))return cache.get(full).exports;
 const m=new Module(full,module);m.filename=full;m.paths=module.paths;cache.set(full,m);
 m.require=request=>request==="@/lib/supabase/client"?{getSupabaseBrowserClient:()=>browserClient}:request.startsWith("@/")?load(request.slice(2)+".ts"):require(request);
 m._compile(ts.transpileModule(fs.readFileSync(full,"utf8"),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2020,esModuleInterop:true}}).outputText,full);return m.exports;
}
const status=load("lib/verification-public-status.ts");
const validity=load("lib/registration-validity.ts");
const planner=load("lib/certificate-batch.ts");
const verification=load("app/api/verify/route.ts");
const issuer=load("app/api/certificates/issue/route.ts");
const actions=load("lib/secure-ministry-verification.ts");
const A="Ministry of Lectors and Commentators",B="Ministry of Liturgical Music",parish="Synthetic Parish";
const today=sql("select (now() at time zone 'Asia/Manila')::date");
const day=offset=>sql("select (date "+q(today)+" + "+offset+")::text");
const lastYear=sql("select (date "+q(today)+" - interval '1 year')::date");
const dateYear=anchor=>validity.expirationOneYearAfter(anchor);
const past=day(-2),tomorrow=day(1);
function log(name,evidence){results.push({name,result:"PASS",evidence});console.log("PASS "+name);}
async function user(label){
 const email="annual-"+label+"-"+randomUUID()+"@example.invalid",password="SyntheticQA-only!7A";
 const created=await service.auth.admin.createUser({email,password,email_confirm:true});
 assert.ifError(created.error);
 const client=createClient(env.API_URL,env.ANON_KEY,{auth:{persistSession:false,autoRefreshToken:false}});
 const signed=await client.auth.signInWithPassword({email,password});assert.ifError(signed.error);
 assert.ok(signed.data.session?.access_token);
 const identity=await client.auth.getUser();assert.ifError(identity.error);assert.equal(identity.data.user.id,created.data.user.id);
 return {client,id:created.data.user.id};
}
function member(label,ministries=[A]){
 const id=randomUUID();
 const uid=sql("insert into public.members(id,first_name,last_name,parish,ministries,service_year) values ("+q(id)+","+q("Synthetic"+label)+",'QA',"+q(parish)+",array["+ministries.map(q).join(",")+"],2026) returning uid");
 const assignments=ministries.map(m=>{const a=randomUUID();sql("insert into public.member_ministries(id,member_id,ministry) values ("+q(a)+","+q(id)+","+q(m)+")");return a;});
 return {id,uid,assignments};
}
function setActive(a,anchor){sql("update public.member_ministries set status='New',start_date="+q(anchor)+",expiration_date="+q(dateYear(anchor))+" where id="+q(a));}
function snapshot(a){return JSON.parse(sql("select to_jsonb(mm)::text from public.member_ministries mm where id="+q(a)));}
function counter(a){return Number(sql("select coalesce(sum(download_count),0) from public.certificate_downloads where member_ministry_id="+q(a)));}
function history(id){return Number(sql("select count(*) from public.recommendation_renewal_batches where id="+q(id)));}
function code(result,expected){assert.equal(result.error?.code,expected,JSON.stringify({code:result.error?.code,message:result.error?.message}));}
const request=(url,body)=>new NextRequest("http://127.0.0.1:3000"+url,{method:"POST",headers:{"content-type":"application/json"},body:JSON.stringify(body)});
async function callIssue(m,a){const r=await issuer.POST(request("/api/certificates/issue",{registryId:m.uid,memberMinistryId:a}));return {status:r.status,data:await r.json()};}
async function lookup(m){const r=await verification.POST(request("/api/verify",{query:m.uid}));assert.equal(r.status,200);const body=await r.json();assert.equal(body.results.length,1);assert.equal(body.results[0].uid,m.uid);return body.results[0];}
const file=()=>new File([Buffer.from("%PDF-1.4\n% synthetic annual-validity QA only\n%%EOF\n")],"synthetic.pdf",{type:"application/pdf"});
async function uploadBatch(admin,batch){
 const name="batch-renewals/"+batch+"/recommendation-letter.pdf";
 const r=await admin.client.storage.from("member-documents").upload(name,file(),{upsert:false,contentType:"application/pdf"});assert.ifError(r.error);return name;
}
function renewArgs(a,date,batch=randomUUID(),doc){return {p_batch_id:batch,p_parish:parish,p_ministry:null,p_document_url:doc??"batch-renewals/"+batch+"/recommendation-letter.pdf",p_renewal_date:date,p_next_renewal_date:dateYear(date),p_membership_ids:[a],p_notes:"Synthetic documented renewal"};}
function verifyArgs(m,a,date=today){return {p_member_id:m.id,p_membership_ids:[a],p_status:"New",p_effective_date:date,p_reason:date===today?null:"Synthetic documented earlier approval"};}
async function run(){
 const [admin,ordinary]=await Promise.all([user("admin"),user("ordinary")]);
 sql("insert into registry_private.registration_administrators(user_id,active) values ("+q(admin.id)+",true)");
 browserClient=admin.client;
 const b=await service.storage.createBucket("member-documents",{public:false});assert.ifError(b.error);
 const boundary=member("Boundary",[A,B]),missing=member("Missing"),expired=member("Expired"),inactive=member("Inactive"),other=member("Foreign"),renewal=member("Renewal"),oldRenewal=member("OldRenewal");
 const a=boundary.assignments[0],pending=boundary.assignments[1],missingId=missing.assignments[0];
 setActive(a,lastYear);assert.equal(snapshot(a).expiration_date,today);
 setActive(expired.assignments[0],sql("select (date "+q(today)+" - interval '1 year' - interval '1 day')::date"));
 sql("update public.member_ministries set status='Inactive' where id="+q(inactive.assignments[0]));
 setActive(renewal.assignments[0],past);setActive(oldRenewal.assignments[0],past);
 // Deliberately reconstruct a historical invalid row, only in this local fixture.
 sql("BEGIN; ALTER TABLE public.member_ministries DISABLE TRIGGER trg_pr55_ministry_one_year; UPDATE public.member_ministries SET status='New',start_date="+q(lastYear)+",expiration_date=NULL WHERE id="+q(missingId)+"; ALTER TABLE public.member_ministries ENABLE TRIGGER trg_pr55_ministry_one_year; COMMIT;");
 assert.equal((await callIssue(boundary,a)).status,422,"old production allocator must reproduce near-expiry rejection");
 assert.equal((await callIssue(missing,missingId)).status,200,"old production allocator must reproduce missing-expiry bypass");
 assert.equal(counter(missingId),1);
 const legacy=renewArgs(oldRenewal.assignments[0],day(-3));
 assert.ifError((await admin.client.rpc("process_recommendation_renewal_batch",legacy)).error);
 assert.equal(history(legacy.p_batch_id),1);
 assert.equal(snapshot(oldRenewal.assignments[0]).renewal_date,day(-3));
 log("Observed production routines reproduced three defects on synthetic records",{oldAllocatorCurrentRejected:true,oldAllocatorMissingAccepted:true,oldRenewalStaleMissingLetterAccepted:true});
 // Exercise the exact operational candidate bytes, outside migration auto-discovery.
 // The disposable local target alone supplies the scoped target fingerprint.
 const candidate=fs.readFileSync(path.join(root,"docs/sql/annual-validity-operational.CANDIDATE.sql"),"utf8");
 assert.match(candidate,/\nCOMMIT;\s*$/);
 const fingerprint=sql("select encode(sha256(convert_to(system_identifier::text||':'||current_database(),'UTF8')),'hex') from pg_catalog.pg_control_system()");
 assert.match(fingerprint,/^[a-f0-9]{64}$/);
 function state(){
  const tables=["members","member_ministries","certificate_downloads","recommendation_renewal_batches","recommendation_renewal_memberships","audit_logs"];
  return {rows:tables.map(t=>sql("select count(*)::text||':'||md5(coalesce(string_agg(md5(to_jsonb(t)::text),',' order by md5(to_jsonb(t)::text)),'')) from public."+t+" t")),storage:sql("select md5(coalesce(string_agg(md5(to_jsonb(o)::text),',' order by md5(to_jsonb(o)::text)),'')) from storage.objects o"),staff:sql("select md5(coalesce(string_agg(md5(to_jsonb(a)::text),',' order by md5(to_jsonb(a)::text)),'')) from registry_private.registration_administrators a"),routines:sql("select jsonb_agg(jsonb_build_array(p.oid,p.proowner,p.proacl,p.prosecdef,p.proconfig,pg_get_functiondef(p.oid)) order by p.oid)::text from pg_proc p where p.oid in ('public.allocate_certificate_issuance(text,uuid)'::regprocedure,'public.process_recommendation_renewal_batch(uuid,text,text,text,date,date,uuid[],text)'::regprocedure,'registry_private.enforce_member_ministry_year_v1()'::regprocedure,'public.check_renewal_admin_access()'::regprocedure)")};
 }
 function apply(body,target,reference="synthetic-local-review-only"){
  return spawnSync("psql",["-X","-q","-v","ON_ERROR_STOP=1","-h",db.hostname,"-p",db.port,"-U",decodeURIComponent(db.username),"-d","postgres"],{input:body,encoding:"utf8",env:{...process.env,PGPASSWORD:decodeURIComponent(db.password),PGOPTIONS:"-c lmr.release_target_fingerprint="+target+(reference?" -c lmr.release_review_reference="+reference:"")}});
 }
 const original=state();
 const wrongTarget=apply(candidate,"0".repeat(64));assert.notEqual(wrongTarget.status,0);assert.match(wrongTarget.stderr,/target identity mismatch/);assert.deepEqual(state(),original);
 const noReview=apply(candidate,fingerprint,"");assert.notEqual(noReview.status,0);assert.match(noReview.stderr,/missing review reference/);assert.deepEqual(state(),original);
 // Explicit unexpected EXECUTE grant must block before any replacement.
 sql("GRANT EXECUTE ON FUNCTION public.allocate_certificate_issuance(text,uuid) TO anon");
 const drift=state();const denied=apply(candidate,fingerprint);assert.notEqual(denied.status,0);assert.match(denied.stderr,/ACL drift/);assert.deepEqual(state(),drift);
 sql("REVOKE EXECUTE ON FUNCTION public.allocate_certificate_issuance(text,uuid) FROM anon");
 assert.deepEqual(state(),original);
 const rollback=apply(candidate.replace(/\nCOMMIT;\s*$/,"\nROLLBACK;\n"),fingerprint);
 assert.equal(rollback.status,0,rollback.stderr);assert.deepEqual(state(),original);
 const patch=apply(candidate,fingerprint);assert.equal(patch.status,0,patch.stderr);
 const after=state();assert.deepEqual({...after,routines:original.routines},original);assert.notEqual(after.routines,original.routines);
 const replay=apply(candidate,fingerprint);assert.notEqual(replay.status,0);assert.match(replay.stderr,/routine definition or owner drift/);assert.deepEqual(state(),after);
 log("Exact operational annual candidate: target/reference/ACL drift denied, full rollback, existing rows and grants preserved, replay denied",{candidateScope:"three routine replacements, no live migration",wrongTargetDenied:true,missingReviewDenied:true,aclDriftDenied:true,rollbackPreserved:true,existingDataPreserved:true,replayDenied:true});
 const record=await lookup(boundary);
 assert.equal(status.getRecordPublicStatus(record.member_ministries).label,"Registered for 1 of 2 ministries");
 assert.equal(status.getMembershipPublicStatus(record.member_ministries.find(x=>x.id===a)).label,"Registered");
 const plan=planner.buildBulkCertificatePlan([record],[A,B]);assert.equal(plan.eligible.length,1);assert.equal(plan.eligible[0].assignment.id,a);
 assert.equal((await callIssue(boundary,a)).status,200);assert.equal((await callIssue(boundary,a)).data.reprintSuffix,"-R2");assert.equal(counter(a),2);
 for(const [m,id] of [[boundary,pending],[missing,missingId],[expired,expired.assignments[0]],[inactive,inactive.assignments[0]],[boundary,other.assignments[0]]]){
  const prior=counter(id);assert.equal((await callIssue(m,id)).status,422);assert.equal(counter(id),prior);
 }
 log("Public exact UID, independent ministries, inclusive today, missing/expired/pending/inactive/foreign denied, atomic reprint",{expiry:today,firstAndReprint:true,bulkEligible:1,invalidCounterUnchanged:true});
 const target=member("Verified",[A,B]),v=target.assignments[0],untouched=target.assignments[1],before=snapshot(untouched);
 const args=verifyArgs(target,v,"2024-02-29");
 code(await ordinary.client.rpc("registry_verify_ministries_v3",args),"42501");
 code(await admin.client.rpc("registry_verify_ministries_v3",args),"22023"); // no letter
 const wrong=await ordinary.client.storage.from("member-documents").upload("attachments/"+randomUUID()+".pdf",file(),{upsert:false});assert.ok(wrong.error);
 await actions.attachPendingMinistryLetter(target.id,v,file());
 assert.equal(snapshot(v).status,"Pending Verification");assert.equal(snapshot(v).expiration_date,null);
 const letter=snapshot(v).document_url;
 const link=await actions.getPendingMinistryLetterReviewUrl(letter);assert.match(link,/^http:\/\/127\.0\.0\.1:/);
 const body=await fetch(link);assert.equal(body.status,200);assert.ok((await body.text()).startsWith("%PDF"));
 const deniedLetter=await ordinary.client.storage.from("member-documents").createSignedUrl(letter,300);assert.ok(deniedLetter.error);
 const future={...verifyArgs(target,v,tomorrow),p_reason:null};code(await admin.client.rpc("registry_verify_ministries_v3",future),"22023");
 const foreign={...args,p_membership_ids:[v,other.assignments[0]]};code(await admin.client.rpc("registry_verify_ministries_v3",foreign),"22023");
 code(await admin.client.rpc("registry_verify_ministries_v3",{...args,p_reason:"short"}),"22023");
 const approved=await actions.verifySelectedMinistries(target.id,[v],"2024-02-29","Synthetic leap-day approval evidence");
 assert.equal(approved.expires_on,"2025-02-28");assert.equal(snapshot(v).expiration_date,"2025-02-28");assert.deepEqual(snapshot(untouched),before);
 assert.equal(sql("select count(*) from public.audit_logs where member_id="+q(target.id)+" and admin_action='MINISTRY_VERIFICATION_BACKDATED'"),"1");
 assert.equal((await callIssue(target,v)).status,422);
 code(await admin.client.rpc("registry_verify_ministries_v3",args),"22023");
 log("Genuine signed verification and private letter: leap clamp, unauthorized/future/foreign/replay denied, untouched sibling preserved",{signedPrivateRead:true,expires:"2025-02-28",siblingUnchanged:true});
 const r=renewal.assignments[0],initial=snapshot(r);
 const nonexistent=renewArgs(r,today);
 code(await admin.client.rpc("process_recommendation_renewal_batch",nonexistent),"22023");assert.equal(history(nonexistent.p_batch_id),0);assert.deepEqual(snapshot(r),initial);
 const batch=randomUUID(),doc=await uploadBatch(admin,batch),correct=renewArgs(r,today,batch,doc);
 code(await ordinary.client.rpc("process_recommendation_renewal_batch",correct),"42501");
 code(await admin.client.rpc("process_recommendation_renewal_batch",{...correct,p_next_renewal_date:tomorrow}),"22023");
 code(await admin.client.rpc("process_recommendation_renewal_batch",{...correct,p_renewal_date:tomorrow,p_next_renewal_date:dateYear(tomorrow)}),"22023");
 code(await admin.client.rpc("process_recommendation_renewal_batch",{...correct,p_membership_ids:[r,pending]}),"22023");
 code(await admin.client.rpc("process_recommendation_renewal_batch",{...correct,p_membership_ids:[r,missingId]}),"22023");
 code(await admin.client.rpc("process_recommendation_renewal_batch",{...correct,p_renewal_date:day(-3),p_next_renewal_date:dateYear(day(-3))}),"22023");
 assert.deepEqual(snapshot(r),initial);assert.equal(history(batch),0);
 const good=await admin.client.rpc("process_recommendation_renewal_batch",correct);assert.ifError(good.error);assert.equal(good.data,batch);
 const updated=snapshot(r);assert.equal(updated.status,"Renewed");assert.equal(updated.renewal_date,today);assert.equal(updated.expiration_date,dateYear(today));assert.equal(history(batch),1);
 assert.equal(sql("select count(*) from public.recommendation_renewal_memberships where batch_id="+q(batch)+" and member_ministry_id="+q(r)),"1");
 code(await admin.client.rpc("process_recommendation_renewal_batch",correct),"22023");assert.equal(history(batch),1);
 const staleBatch=randomUUID(),staleDoc=await uploadBatch(admin,staleBatch);
 code(await admin.client.rpc("process_recommendation_renewal_batch",renewArgs(r,past,staleBatch,staleDoc)),"22023");assert.equal(history(staleBatch),0);assert.deepEqual(snapshot(r),updated);
 log("Genuine signed batch renewal: correct anniversary, private letter, exact scope, future/stale/missing/unauthorized/no replay",{historyRows:1,validUntil:dateYear(today)});
 // Keep actual role expectations explicit; local fixture has read-only core table grants.
 code(await ordinary.client.rpc("allocate_certificate_issuance",{p_registry_id:boundary.uid,p_member_ministry_id:a}),"42501");
 assert.equal(sql("select has_function_privilege('authenticated','public.allocate_certificate_issuance(text,uuid)','EXECUTE')"),"f");
 const direct=await ordinary.client.from("member_ministries").update({status:"New",start_date:today,expiration_date:dateYear(today)}).eq("id",pending);
 assert.ok(direct.error);assert.equal(snapshot(pending).status,"Pending Verification");
 assert.match(sql("update public.member_ministries set status='New',start_date="+q(tomorrow)+",expiration_date="+q(dateYear(tomorrow))+" where id="+q(pending),true),/Active ministry registration/);
 assert.match(sql("update public.member_ministries set status='New',start_date="+q(today)+",expiration_date=NULL where id="+q(pending),true),/Active ministry registration/);
 assert.equal(snapshot(pending).status,"Pending Verification");
 sql("update registry_private.registration_administrators set active=false,revoked_at=now() where user_id="+q(admin.id));
 code(await admin.client.rpc("registry_verify_ministries_v3",verifyArgs(boundary,pending)),"42501");
 code(await admin.client.rpc("process_recommendation_renewal_batch",correct),"42501");
 log("Revoked signed session denied, service-only allocation, new invalid/future anchor rejected",{revocationImmediate:true,productionParityNotClaimed:true});
}
run().catch(e=>{console.error(e.message);process.exitCode=1}).finally(()=>{fs.mkdirSync("annual-validity-qa-artifacts",{recursive:true});fs.writeFileSync("annual-validity-qa-artifacts/results.json",JSON.stringify(results,null,2));console.log(JSON.stringify(results,null,2));if(results.length!==6)process.exitCode=1;});
