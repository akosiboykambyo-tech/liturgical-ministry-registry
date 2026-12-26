// Exact assembled DDL rehearsal on a fresh, populated local Supabase stack.
const assert=require("node:assert/strict"),fs=require("node:fs"),path=require("node:path");
const {spawnSync,execFileSync}=require("node:child_process"),{randomUUID,createHash}=require("node:crypto");
const {createClient}=require("@supabase/supabase-js");
const root=path.resolve(__dirname,"../..");
const env=Object.fromEntries(fs.readFileSync(process.env.RC1_LOCAL_ENV,"utf8").split(/\r?\n/).filter(s=>/^[A-Z_]+=/.test(s)).map(s=>{const i=s.indexOf("=");return[s.slice(0,i),s.slice(i+1).replace(/^["']|["']$/g,"")]}));
assert.equal(process.env.CI,"true");
assert.match(env.API_URL,/^http:\/\/(127\.0\.0\.1|localhost):\d+$/);
const db=new URL(env.DB_URL);assert.ok(["127.0.0.1","localhost"].includes(db.hostname));assert.equal(db.pathname,"/postgres");
assert.ok(env.ANON_KEY&&env.SERVICE_ROLE_KEY);
const esc=s=>"'"+String(s).replaceAll("'","''")+"'";
const base=["-X","-qAt","-v","ON_ERROR_STOP=1","-h",db.hostname,"-p",db.port,"-U",decodeURIComponent(db.username),"-d","postgres"];
function psql(input,options=""){return spawnSync("psql",base,{input,encoding:"utf8",env:{...process.env,PGPASSWORD:decodeURIComponent(db.password),PGOPTIONS:options}});}
function sql(input){const r=psql(input);assert.equal(r.status,0,r.stderr);if(r.stderr.includes("NATIVE DISTANCE EQUIVALENCE:"))console.log(r.stderr.split("\n").filter(x=>x.includes("NATIVE DISTANCE EQUIVALENCE:")).join("\n"));return r.stdout.trim();}
assert.equal(sql("select marker from registry_private.v2_disposable_fixture"),"synthetic-rc1-v2");
assert.equal(sql("select to_regclass('registry_private.identity_review_cases') is null"),"t");
const service=createClient(env.API_URL,env.SERVICE_ROLE_KEY,{auth:{persistSession:false,autoRefreshToken:false}});
const candidate=fs.readFileSync(path.join(root,"docs/sql/rc1-consolidated-operational.CANDIDATE.sql"),"utf8");
const catalogFile=fs.readFileSync(path.join(root,"docs/release/rc1-gate5-production-catalog-fingerprint.sql"),"utf8");
const query=catalogFile.slice(catalogFile.indexOf("WITH rels AS"),catalogFile.lastIndexOf("ROLLBACK;")).trim().replace(/;$/,"");
const results=[];
function log(name,evidence){results.push({name,result:"PASS",evidence});console.log("PASS "+name);}
const target=sql("select encode(sha256(convert_to(system_identifier::text||':'||current_database(),'UTF8')),'hex') from pg_catalog.pg_control_system()");
const options=(t=target,ref="synthetic-atomic-review-only")=>"-c lmr.release_target_fingerprint="+t+(ref?" -c lmr.release_review_reference="+ref:"");
const tables=["public.members","public.member_ministries","public.duplicate_flags","public.import_batches","public.audit_logs","public.certificate_downloads","public.recommendation_renewal_batches","public.recommendation_renewal_memberships","public.scanned_duplicates","public.renewal_review_items","public.name_correction_requests","public.public_reports","public.system_settings","public.signatories","public.fs_staff_grants","registry_private.registration_administrators","storage.objects","storage.buckets","auth.users"];
function snapshot(){return Object.fromEntries(tables.map(t=>[t,sql("select count(*)::text||':'||md5(coalesce(string_agg(md5((to_jsonb(t)-'identity_revision')::text),',' order by md5((to_jsonb(t)-'identity_revision')::text)),'')) from "+t+" t;")]));}
function catalog(){return JSON.parse(sql('SET search_path="$user",public,extensions; SELECT to_jsonb(c)::text FROM ('+query+') c;'));}
function deny(input,opts,pattern){const r=psql(input,opts);assert.notEqual(r.status,0);assert.match(r.stderr,pattern);return r;}
async function user(label){
 const email="atomic-"+label+"-"+randomUUID()+"@example.invalid",password="SyntheticAtomicOnly!8B";
 const c=await service.auth.admin.createUser({email,password,email_confirm:true});assert.ifError(c.error);
 const client=createClient(env.API_URL,env.ANON_KEY,{auth:{persistSession:false,autoRefreshToken:false}});
 const s=await client.auth.signInWithPassword({email,password});assert.ifError(s.error);
 assert.equal((await client.auth.getUser()).data.user.id,c.data.user.id);
 return {id:c.data.user.id,client};
}
async function rpc(client,name,args={}){const r=await client.rpc(name,args);assert.ifError(r.error);return r.data;}
async function main(){
 const [registry,cowl,curia,ordinary]=await Promise.all(["registry","cowl","curia","ordinary"].map(user));
 assert.ifError((await service.storage.createBucket("member-documents",{public:false})).error);
 sql("insert into registry_private.registration_administrators(user_id,active) values ("+esc(registry.id)+",true)");
 for(const [u,role] of [[cowl,"cowl_financial_workspace_viewer"],[curia,"curia_financial_workspace_viewer"]]){
  sql("insert into public.fs_staff_grants(user_id,role_code,granted_by,authorization_reference) values ("+esc(u.id)+","+esc(role)+","+esc(registry.id)+",'Synthetic atomic pre-existing approval')");
 }
 sql("INSERT INTO public.members(id,first_name,last_name,parish,ministries,service_year,notes) SELECT gen_random_uuid(),'Legacy'||g,'Atomic'||g,'Synthetic Parish',ARRAY['Mother Butler Guild'],2026,'Synthetic legacy record' FROM generate_series(1,100) g;");
 sql("INSERT INTO public.member_ministries(member_id,ministry,status,start_date,expiration_date) SELECT id,'Mother Butler Guild','New',(now() at time zone 'Asia/Manila')::date,((now() at time zone 'Asia/Manila')::date+interval '1 year')::date FROM public.members;");
 sql("SELECT registry_private.registry_sync_member_mirror_v1(id) FROM public.members;");
 // Populate before migration, not by bypassing the migrated identity trigger.
 sql(fs.readFileSync(path.join(root,"tests/qa/rc1-atomic-25k-pre-v2-seed.sql"),"utf8"));
 assert.equal(sql("select count(*) from public.members"),"25000");
 assert.equal(sql("select count(*) from public.member_ministries"),"25000");
 sql("INSERT INTO public.duplicate_flags(id,existing_member_id,incoming_data,resolved) SELECT gen_random_uuid(),id,jsonb_build_object('first_name',first_name,'last_name',last_name,'parish',parish,'service_year',2026,'ministries',to_jsonb(ministries)),false FROM public.members WHERE first_name='Legacy1';");
 sql("INSERT INTO public.import_batches(file_hash,file_name,row_count,unique_inserted,duplicates_routed,status,completed_at) VALUES(repeat('a',64),'atomic-legacy.csv',100,99,1,'completed',now());");
 const selected=JSON.parse(sql("SELECT jsonb_build_object('member',m.id,'uid',m.uid,'assignment',mm.id) FROM public.members m JOIN public.member_ministries mm ON mm.member_id=m.id WHERE m.first_name='Legacy1';"));
 const letter="attachments/"+randomUUID()+".pdf";assert.ifError((await registry.client.storage.from("member-documents").upload(letter,Buffer.from("%PDF-1.4\nsynthetic pre-migration proof"),{contentType:"application/pdf",upsert:false})).error);
 sql("UPDATE public.member_ministries SET document_url="+esc(letter)+",document_uploaded_at=now() WHERE id="+esc(selected.assignment));
 sql("INSERT INTO public.certificate_downloads(member_id,member_ministry_id,ministry,download_count) VALUES("+esc(selected.member)+","+esc(selected.assignment)+",'Mother Butler Guild',1)");
 const before=snapshot(),beforeCatalog=catalog();
 assert.match(before["public.members"],/^25000:/);assert.match(before["public.member_ministries"],/^25000:/);
 assert.match(before["storage.objects"],/^1:/);
 deny(candidate,options("0".repeat(64)),/target mismatch/);
 deny(candidate,options(target,""),/missing review reference/);
 deny(candidate,options(),/source catalog mismatch|refuses disposable fixture/);
 assert.deepEqual(snapshot(),before);assert.deepEqual(catalog(),beforeCatalog);
 // The committed candidate itself is never permitted on this synthetic catalog.
 // Change only the production baseline guard in a temporary in-memory test copy.
 // Keep target guard, all 15 ordered DDL tranches and all postflight checks exact.
 const g=/DO \$production_catalog\$[\s\S]*?END \$production_catalog\$;/g;
 assert.equal([...candidate.matchAll(g)].length,1);
 const localGuard="DO $production_catalog$\nBEGIN\n IF current_database()<>'postgres' OR NOT EXISTS(SELECT 1 FROM registry_private.v2_disposable_fixture WHERE marker='synthetic-rc1-v2') THEN RAISE EXCEPTION 'Disposable exact-catalog rehearsal required'; END IF;\n IF (SELECT to_jsonb(c) FROM pg_temp.rc1_source_catalog c) IS DISTINCT FROM "+esc(JSON.stringify(beforeCatalog))+"::jsonb THEN RAISE EXCEPTION 'Local source catalog drift'; END IF;\nEND $production_catalog$;";
 const local=candidate.replace(g,()=>localGuard);
 assert.match(local,/\nCOMMIT;\s*$/);
 const failed=local.replace(/\nCOMMIT;\s*$/,()=>"\nDO $qa_abort$ BEGIN RAISE EXCEPTION 'Synthetic intentional transaction abort'; END $qa_abort$;\nCOMMIT;\n");
 deny(failed,options(),/Synthetic intentional transaction abort/);
 assert.deepEqual(snapshot(),before);assert.deepEqual(catalog(),beforeCatalog);
 assert.equal(sql("select to_regclass('registry_private.identity_review_cases') is null"),"t");
 log("Production guard rejects wrong target, missing reference and representative fixture; injected late DDL failure rolls back every tranche",{tables:tables.length,sourceCatalogSections:beforeCatalog.catalog_fingerprints.length});
 const applied=psql(local,options());assert.equal(applied.status,0,applied.stderr);
 assert.deepEqual(snapshot(),before);
 assert.equal(sql("select count(*)=25000 and bool_and(identity_revision=1) from public.members"),"t");
 assert.equal(sql("select to_regclass('public.unique_member_registry_idx') is null and to_regclass('public.uq_members_name_parish_ministries') is null and to_regclass('public.v2_members_exact_names_idx') is not null"),"t");
 assert.equal(sql("select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='registry_private' and p.proname like '%fixture%'"),"0");
 assert.equal(sql("select count(*) from registry_private.v2_launch_staff_appointments"),"0");
 assert.equal(sql("select count(*) from registry_private.v2_release_state where phase='prepared'"),"1");
 const afterCatalog=catalog();deny(local,options(),/Local source catalog drift/);assert.deepEqual(catalog(),afterCatalog);assert.deepEqual(snapshot(),before);
 const retained=await registry.client.storage.from("member-documents").download(letter);assert.ifError(retained.error);assert.equal(await retained.data.text(),"%PDF-1.4\nsynthetic pre-migration proof");
 log("Atomic 15-tranche apply preserved every existing row and uploaded bytes; no fixture issuers, staff reassignment or activation; replay denied",{legacyMembers:25000,legacyAssignments:25000,tableFingerprints:tables.length});
 let status;
 for(let n=0;n<30;n++){const r=await service.rpc("registry_release_status_v1");if(!r.error){status=r.data;break;}await new Promise(r=>setTimeout(r,250));}
 assert.equal(status?.compatible,true);assert.equal(status.target_fingerprint,target);assert.equal(status.phase,"prepared");assert.equal(status.activated,false);
 assert.equal((await registry.client.rpc("registry_release_status_v1")).error?.code,"42501");
 const drift=sql("BEGIN; GRANT EXECUTE ON FUNCTION public.registry_release_status_v1() TO authenticated; SELECT public.registry_release_status_v1()->>'compatible'; ROLLBACK;");
 assert.equal(drift,"false");assert.equal((await rpc(service,"registry_release_status_v1")).compatible,true);
 log("Read-only target/schema readiness fails on catalog drift; protected service RPC reports prepared, never activated",{activated:false,driftRejected:true});
 const grantBefore=sql("select md5(jsonb_agg(to_jsonb(x) order by id)::text) from public.fs_staff_grants x");
 assert.equal((await registry.client.rpc("staff_access_launch_roster_v1")).error?.code,"42501");
 deny("select registry_private.v2_bind_launch_staff("+[registry.id,cowl.id,curia.id,"Synthetic approved existing accounts"].map(esc).join(",")+");","",/Owner, target and independent review/);
 const binding=psql("select registry_private.v2_bind_launch_staff("+[registry.id,cowl.id,curia.id,"Synthetic approved existing accounts"].map(esc).join(",")+");",options());
 assert.equal(binding.status,0,binding.stderr);assert.equal(JSON.parse(binding.stdout).status,"bound");
 assert.equal(sql("select md5(jsonb_agg(to_jsonb(x) order by id)::text) from public.fs_staff_grants x"),grantBefore);
 const data={first_name:"AtomicNew",last_name:"Fixture",parish:"Synthetic Parish",ministries:["Mother Butler Guild"],service_year:2026,notes:null};
 // Prepared is a database fence, not just a hidden UI. Even signed Registry
 // and service credentials cannot use new v2 mutation/roster paths yet.
 assert.equal((await registry.client.rpc("staff_access_launch_roster_v1")).error?.code,"42501");
 assert.equal((await registry.client.rpc("registry_submit_registration_v2",{p_request_id:randomUUID(),p_data:data})).error?.code,"42501");
 const raw=Buffer.from("Synthetic atomic CSV bytes");
 const manifestArgs={p_actor:registry.id,p_file_name:"atomic.csv",p_bytes_hex:raw.toString("hex"),p_rows:[{...data,first_name:"AtomicCsv",row_number:1}]};
 assert.equal((await service.rpc("registry_issue_application_csv_manifest_v2",manifestArgs)).error?.code,"42501");
 assert.equal((await rpc(service,"registry_release_status_v1")).activated,false);
 const artifact=createHash("sha256").update(candidate).digest("hex"),appSha=execFileSync("git",["rev-parse","HEAD"],{encoding:"utf8"}).trim();
 const ref="synthetic-atomic-review-only",recovery="synthetic-local-recovery-only",change="synthetic-local-change-window";
 const activate=(cat=status.catalog_fingerprint,rev=ref)=>"select registry_private.v2_activate_release("+[cat,artifact,appSha,rev,recovery,change].map(esc).join(",")+");";
 deny(activate("0".repeat(64)),options(),/Activation catalog mismatch/);
 deny(activate(status.catalog_fingerprint,""),options(),/references required/);
 // Disposable stack only: prove a public-bucket drift denies owner activation and status.
 assert.ifError((await service.storage.updateBucket("member-documents",{public:true})).error);
 try {
  const publicStatus=await rpc(service,"registry_release_status_v1");assert.equal(publicStatus.compatible,false);assert.equal(publicStatus.activated,false);
  deny(activate(),options(),/Private member-documents bucket required for activation/);
 } finally {assert.ifError((await service.storage.updateBucket("member-documents",{public:false})).error);}
 assert.equal((await rpc(service,"registry_release_status_v1")).compatible,true);
 assert.equal((await rpc(service,"registry_release_status_v1")).activated,false);
 const active=psql(activate(),options());assert.equal(active.status,0,active.stderr);assert.equal(active.stdout.trim(),"active");
 const ready=await rpc(service,"registry_release_status_v1");assert.equal(ready.activated,true);assert.equal(ready.application_sha,appSha);assert.equal(ready.artifact_sha256,artifact);
 const roster=await rpc(registry.client,"staff_access_launch_roster_v1");assert.equal(roster.users.length,3);assert.equal(roster.mutationsEnabled,false);
 for(const u of [cowl,curia,ordinary])assert.equal((await u.client.rpc("staff_access_launch_roster_v1")).error?.code,"42501");
 log("Existing three-account binding preserves grants; prepared DB denies v2 paths; exact synthetic activation succeeds only with matching catalog and references",{boundAccounts:3,preparedDenied:true,wrongCatalogDenied:true,activatedLocalOnly:true,publicBucketActivationDenied:true});
 const result=await rpc(registry.client,"registry_submit_registration_v2",{p_request_id:randomUUID(),p_data:data});assert.equal(result.status,"created");
 const duplicate=await rpc(registry.client,"registry_submit_registration_v2",{p_request_id:randomUUID(),p_data:data});assert.equal(duplicate.status,"review_required");
 assert.equal((await ordinary.client.rpc("registry_submit_registration_v2",{p_request_id:randomUUID(),p_data:data})).error?.code,"42501");
 const issued=await rpc(service,"allocate_certificate_issuance",{p_registry_id:selected.uid,p_member_ministry_id:selected.assignment});
 assert.equal(issued[0].issuance_number,2);
 assert.equal((await registry.client.rpc("allocate_certificate_issuance",{p_registry_id:selected.uid,p_member_ministry_id:selected.assignment})).error?.code,"42501");
 const manifest=await rpc(service,"registry_issue_application_csv_manifest_v2",manifestArgs);
 assert.equal(manifest.row_count,1);
 assert.equal((await registry.client.rpc("registry_issue_application_csv_manifest_v2",{p_actor:registry.id,p_file_name:"atomic.csv",p_bytes_hex:raw.toString("hex"),p_rows:[data]})).error?.code,"42501");
 const badWrite=await service.from("members").update({notes:"denied"}).eq("id",selected.member);assert.ok(badWrite.error);
 // The complete production-ordered DDL is now active in the isolated stack.
 // Measure the fresh catalog and staff fence at every real signed call.
 await require("./rc1-migrated-volume-qa.cjs").run({root,env,sql,registry,ordinary,service,selected,rpc,log});
 // Change a single effective function grant. Both readiness and the direct
 // signed mutation path must fail until the exact catalog is restored.
 sql("GRANT EXECUTE ON FUNCTION public.registry_release_status_v1() TO authenticated;");
 assert.equal((await rpc(service,"registry_release_status_v1")).activated,false);
 assert.equal((await registry.client.rpc("registry_submit_registration_v2",{p_request_id:randomUUID(),p_data:data})).error?.code,"42501");
 sql("REVOKE EXECUTE ON FUNCTION public.registry_release_status_v1() FROM authenticated;");
 assert.equal((await rpc(service,"registry_release_status_v1")).activated,true);
 // Disposable stack only. Storage public access itself is outside the Registry gate;
 // do not infer byte confidentiality while the bucket is public. Verify Registry denial.
 const guest=createClient(env.API_URL,env.ANON_KEY,{auth:{persistSession:false,autoRefreshToken:false}});
 const assertBucketDriftDenied=async()=>{
  const s=await rpc(service,"registry_release_status_v1");assert.equal(s.compatible,false);assert.equal(s.activated,false);
  assert.equal((await registry.client.rpc("registry_submit_registration_v2",{p_request_id:randomUUID(),p_data:data})).error?.code,"42501");
  assert.equal((await service.rpc("registry_issue_application_csv_manifest_v2",manifestArgs)).error?.code,"42501");
 };
 assert.ifError((await service.storage.updateBucket("member-documents",{public:true})).error);
 try {await assertBucketDriftDenied();} finally {assert.ifError((await service.storage.updateBucket("member-documents",{public:false})).error);}
 assert.equal((await rpc(service,"registry_release_status_v1")).activated,true);
 // Only after all preservation/workload checks: remove the sole synthetic object
 // and bucket via Storage API, then recreate and confirm the original synthetic bytes.
 assert.equal(sql("select count(*) from storage.objects where bucket_id='member-documents'"),"1");
 assert.ifError((await service.storage.from("member-documents").remove([letter])).error);
 assert.ifError((await service.storage.deleteBucket("member-documents")).error);
 try {await assertBucketDriftDenied();} finally {
  assert.ifError((await service.storage.createBucket("member-documents",{public:false})).error);
  assert.ifError((await registry.client.storage.from("member-documents").upload(letter,Buffer.from("%PDF-1.4\nsynthetic pre-migration proof"),{contentType:"application/pdf",upsert:false})).error);
 }
 assert.equal((await rpc(service,"registry_release_status_v1")).activated,true);
 const restored=await registry.client.storage.from("member-documents").download(letter);assert.ifError(restored.error);assert.equal(await restored.data.text(),"%PDF-1.4\nsynthetic pre-migration proof");
 for(const client of [guest,ordinary.client,cowl.client,curia.client])assert.ok((await client.storage.from("member-documents").download(letter)).error);
 // A second app version, then withdrawal: registration never needs a new activation.
 const nextSha="c".repeat(40),versions=async()=>(await rpc(service,"registry_release_status_v1")).approved_application_shas;
 const approve=psql("select registry_private.v2_approve_release_version("+[status.catalog_fingerprint,artifact,nextSha,ref,recovery,change].map(esc).join(",")+");",options());
 assert.equal(approve.status,0,approve.stderr);assert.equal(approve.stdout.trim(),"approved");assert.deepEqual(await versions(),[nextSha,appSha]);
 const withdraw=psql("select registry_private.v2_withdraw_release_version("+esc(nextSha)+",'Synthetic withdrawal reference');",options());
 assert.equal(withdraw.status,0,withdraw.stderr);assert.deepEqual(await versions(),[appSha]);
 const freeze=psql("select registry_private.v2_freeze_release('Synthetic emergency freeze reference');",options());
 assert.equal(freeze.status,0,freeze.stderr);assert.equal(freeze.stdout.trim(),"frozen");
 assert.equal((await rpc(service,"registry_release_status_v1")).activated,false);
 assert.equal((await registry.client.rpc("registry_submit_registration_v2",{p_request_id:randomUUID(),p_data:data})).error?.code,"42501");
 deny(activate(),options(),/not prepared or already activated/);
 log("Genuine signed v2 creation, duplicate routing, certificate counter and service-only manifest; schema drift and freeze deny direct RPC; no reactivation",{newRecord:true,duplicateReview:true,certificateReprint:true,manifestIssued:true,serviceDirectWriteDenied:true,driftDenied:true,publicBucketDriftDenied:true,missingBucketDriftDenied:true,privateBytesRestored:true,unauthorizedPrivateDownloadDenied:true,freezeDenied:true});
}
main().catch(e=>{console.error(e.message);process.exitCode=1;}).finally(()=>{fs.mkdirSync("rc1-atomic-evidence",{recursive:true});fs.writeFileSync("rc1-atomic-evidence/results.json",JSON.stringify({candidateSha256:createHash("sha256").update(candidate).digest("hex"),results},null,2));if(results.length!==7)process.exitCode=1;});
