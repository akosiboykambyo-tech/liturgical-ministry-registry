// Disposable proof of actual Storage-byte verification. No operational verifier,
// receipt issuer or new evidence collection policy is enabled by this script.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import {createHash,randomUUID} from 'node:crypto';
import {spawnSync} from 'node:child_process';
assert.equal(process.env.CI,'true');
const env=Object.fromEntries(fs.readFileSync(process.env.RC1_LOCAL_ENV,'utf8').split(/\r?\n/).filter(s=>/^[A-Z_]+=/u.test(s)).map(s=>{const i=s.indexOf('=');return[s.slice(0,i),s.slice(i+1).replace(/^["']|["']$/g,'')]}));
assert.match(env.API_URL||'',/^http:\/\/(127\.0\.0\.1|localhost):\d+$/);
assert.ok(env.SERVICE_ROLE_KEY&&env.ANON_KEY&&env.DB_URL);
const db=new URL(env.DB_URL);
assert.ok(['127.0.0.1','localhost'].includes(db.hostname));
assert.equal(db.pathname,'/postgres');
function sql(q){
 const x=spawnSync('psql',['-X','-At','-v','ON_ERROR_STOP=1','-h',db.hostname,'-p',db.port,'-U',decodeURIComponent(db.username),'-d','postgres','-c',q],{encoding:'utf8',env:{...process.env,PGPASSWORD:decodeURIComponent(db.password)}});
 assert.equal(x.status,0,'Local SQL metadata assertion failed');
 return x.stdout.trim();
}
assert.equal(sql("select marker from registry_private.v2_disposable_fixture"),'synthetic-rc1-v2');
const bucket='lmr-v2-evidence-qa-'+randomUUID();
const path='synthetic/'+randomUUID()+'.bin';
assert.match(bucket,/^[a-z0-9-]+$/);
assert.match(path,/^synthetic\/[0-9a-f-]+\.bin$/);
const origin=env.API_URL+'/storage/v1';
const sha=(bytes)=>createHash('sha256').update(bytes).digest('hex');
async function request(url,method='GET',body,token=env.SERVICE_ROLE_KEY,headers={}){
 return fetch(origin+url,{method,headers:{apikey:token,authorization:'Bearer '+token,...headers},body,signal:AbortSignal.timeout(20000)});
}
async function check(r,label){assert.ok(r.ok,label+' HTTP '+r.status);return r}
async function upload(bytes,upsert=false){
 await check(await request('/object/'+bucket+'/'+path,'POST',bytes,env.SERVICE_ROLE_KEY,{'content-type':'application/octet-stream','x-upsert':String(upsert)}),'synthetic upload');
}
function metadata(){
 const raw=sql("select jsonb_build_object('id',o.id,'version',to_jsonb(o)->>'version','created_at',o.created_at,'updated_at',o.updated_at,'metadata',o.metadata,'bucket_public',b.public)::text from storage.objects o join storage.buckets b on b.id=o.bucket_id where o.bucket_id='"+bucket+"' and o.name='"+path+"'");
 return raw?JSON.parse(raw):null;
}
async function receipt(){
 const before=metadata();assert.ok(before&&before.bucket_public===false,'Existing private object required');
 const r=await check(await request('/object/authenticated/'+bucket+'/'+path),'existing byte download');
 const bytes=Buffer.from(await r.arrayBuffer());
 assert.ok(bytes.length>0&&bytes.length<=1024,'Unexpected fixture bytes');
 const after=metadata();assert.deepEqual(after,before,'Metadata changed during byte read');
 return {sha256:sha(bytes),size:bytes.length,object:after};
}

const lit=s=>"'"+String(s).replaceAll("'","''")+"'";
async function api(path,body,token=env.ANON_KEY){
 const res=await fetch(env.API_URL+path,{method:'POST',headers:{apikey:env.ANON_KEY,authorization:'Bearer '+token,'content-type':'application/json'},body:JSON.stringify(body),signal:AbortSignal.timeout(20000)});
 return {status:res.status,ok:res.ok,data:await res.json()};
}
async function user(kind){
 const email='v2-evidence-'+kind+'@local.invalid',password='Synthetic-only-evidence!7a';
 const s=await api('/auth/v1/signup',{email,password});assert.ok(s.ok&&s.data?.user?.id);
 const t=await api('/auth/v1/token?grant_type=password',{email,password});assert.ok(t.ok&&t.data?.access_token);
 assert.match(s.data.user.id,/^[0-9a-f-]{36}$/i);return {id:s.data.user.id,token:t.data.access_token};
}
const [a,b,c,d]=await Promise.all(['submitter','reviewer','custodian','unrelated'].map(user));
for(const x of [a,b,c,d])sql("insert into registry_private.registration_administrators(user_id,active) values ("+lit(x.id)+",true)");
for(const x of [a,b,c])sql("insert into registry_private.identity_reviewer_grants(user_id,granted_by) values ("+lit(x.id)+","+lit(x===a?b.id:a.id)+")");
for(const x of [a,c])sql("insert into registry_private.v2_evidence_custodian_grants(user_id,granted_by) values ("+lit(x.id)+","+lit(x===a?b.id:a.id)+")");
const rpc=(u,n,p)=>api('/rest/v1/rpc/'+n,p,u.token);
const ok=async(u,n,p)=>{const r=await rpc(u,n,p);assert.ok(r.ok,n+' HTTP '+r.status+' SQLSTATE '+r.data?.code);return r.data};
const denied=async(u,n,p,code='42501')=>{const r=await rpc(u,n,p);assert.equal(r.ok,false,n+' accepted');assert.equal(r.data?.code,code);assert.ok((code==='42501'?[401,403]:[400]).includes(r.status));};
const reg={first_name:'DocumentReceipt',last_name:'SyntheticCase',parish:'Synthetic Evidence Parish',service_year:2026,ministries:['Mother Butler Guild']};
const make=(p)=>ok(a,'registry_submit_registration_v2',{p_request_id:randomUUID(),p_data:p});
await check(await request('/bucket','POST',JSON.stringify({id:bucket,name:bucket,public:false}),env.SERVICE_ROLE_KEY,{'content-type':'application/json'}),'private synthetic bucket');
try{
 // Already submitted synthetic object precedes intake. No real document.
 const bytes=Buffer.from('Synthetic pre-existing authorized recommendation document A','utf8');
 await upload(bytes);
 const submittedAt=sql('select clock_timestamp()');
 const first=await make(reg);assert.equal(first.status,'created');
 const pending=await make(reg);assert.equal(pending.status,'review_required');
 const caseId=pending.case_id,version=pending.version;
 const read={p_case_id:caseId,p_expected_version:version};
 const verified=await receipt();assert.equal(verified.sha256,sha(bytes));
 assert.equal((await ok(b,'registry_get_incoming_evidence_references_v2',read)).references.length,0);
 const signature="registry_private.v2_issue_fixture_document_receipt(uuid,integer,uuid,text,text,text,jsonb,text,bigint,timestamptz)";
 for(const role of ['anon','authenticated','service_role']){
  assert.equal(sql("select has_function_privilege("+lit(role)+","+lit(signature)+",'EXECUTE')"),'f');
  assert.equal(sql("select has_table_privilege("+lit(role)+",'registry_private.v2_existing_document_receipts','INSERT')"),'f');
 }
 const args=[lit(caseId),version,lit(randomUUID()),lit('recommendation_letter'),lit(bucket),lit(path),lit(JSON.stringify(verified.object))+'::jsonb',lit(verified.sha256),verified.size,lit(submittedAt)+'::timestamptz'];
 const rid=sql('select registry_private.v2_issue_fixture_document_receipt('+args.join(',')+')');
 assert.match(rid,/^[0-9a-f-]{36}$/i);
 const att={p_request_id:randomUUID(),p_receipt_id:rid,p_reason:'Synthetic custodian independently reviewed pre-existing documentary material.'};
 await denied(a,'registry_attest_existing_document_v2',att);
 await denied(d,'registry_attest_existing_document_v2',att);
 assert.equal((await ok(b,'registry_get_incoming_evidence_references_v2',read)).references.length,0);
 const approved=await ok(c,'registry_attest_existing_document_v2',att);assert.equal(approved.status,'attested');
 assert.deepEqual(await ok(c,'registry_attest_existing_document_v2',att),approved);
 const refs=await ok(b,'registry_get_incoming_evidence_references_v2',read);
 assert.equal(refs.references.length,1);assert.equal(refs.references[0].receipt_id,rid);
 assert.equal(refs.references[0].byte_sha256,verified.sha256);
 assert.equal(refs.references[0].object_path,undefined);
 assert.equal(refs.terminal_authorized,false);
 assert.equal((await ok(c,'registry_get_incoming_evidence_references_v2',read)).references.length,0);
 await denied(a,'registry_get_incoming_evidence_references_v2',read);
 await denied(d,'registry_get_incoming_evidence_references_v2',read);
 console.log('PASS EVIDENCE REFERENCE: trusted fixture byte receipt, prior submission, independent custodian, private issuer, case-scoped reviewer and idempotency');
 // A valid receipt is not terminal authorization.
 await denied(b,'registry_resolve_identity_review_with_evidence_v2',{p_request_id:randomUUID(),p_case_id:caseId,p_expected_version:version,p_decision:'different_person',p_target_candidate_id:null,p_reason:'Synthetic existing document reference is not a terminal authorization.',p_evidence:[]});
 assert.equal(sql("select count(*) from public.members where first_name='DocumentReceipt' and last_name='SyntheticCase'"),'1');
 // Revocation hides reference immediately, even with original bearer token.
 sql("update registry_private.v2_evidence_custodian_grants set active=false,revoked_at=now() where user_id="+lit(c.id));
 assert.equal((await ok(b,'registry_get_incoming_evidence_references_v2',read)).references.length,0);
 await denied(c,'registry_attest_existing_document_v2',att);
 sql("update registry_private.v2_evidence_custodian_grants set active=true,revoked_at=null where user_id="+lit(c.id));
 console.log('PASS EVIDENCE REFERENCE: current custodian authorization and terminal fail-closed');
 // Same-path replacement invalidates metadata/version; missing object fails too.
 await upload(Buffer.from('Synthetic replacement document B','utf8'),true);
 const after=await receipt();assert.notEqual(after.sha256,verified.sha256);
 assert.equal((await ok(b,'registry_get_incoming_evidence_references_v2',read)).references.length,0);
 await check(await request('/object/'+bucket,'DELETE',JSON.stringify({prefixes:[path]}),env.SERVICE_ROLE_KEY,{'content-type':'application/json'}),'synthetic object delete');
 assert.equal((await ok(b,'registry_get_incoming_evidence_references_v2',read)).references.length,0);
 assert.equal(sql("select count(*) from registry_private.v2_document_attestations where receipt_id="+lit(rid)),'1');
 console.log('PASS EVIDENCE REFERENCE: changed and deleted source rejected; original attestation retained');
}finally{
 await request('/object/'+bucket,'DELETE',JSON.stringify({prefixes:[path]}),env.SERVICE_ROLE_KEY,{'content-type':'application/json'});
 await request('/bucket/'+bucket,'DELETE');
}
