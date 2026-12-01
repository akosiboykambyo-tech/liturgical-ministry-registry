// Disposable local Supabase only. No real member data or external credentials.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import {randomUUID,createHash} from 'node:crypto';
import {spawnSync} from 'node:child_process';
import {performance} from 'node:perf_hooks';
const env=Object.fromEntries(fs.readFileSync(process.env.RC1_LOCAL_ENV,'utf8').split(/\r?\n/).filter(s=>/^[A-Z_]+=/u.test(s)).map(s=>{const i=s.indexOf('=');return[s.slice(0,i),s.slice(i+1).replace(/^["']|["']$/g,'')]}));
assert.equal(process.env.CI,'true');
assert.match(env.API_URL||'',/^http:\/\/(127\.0\.0\.1|localhost):\d+$/);
assert.ok(env.ANON_KEY&&env.DB_URL);
const db=new URL(env.DB_URL);assert.ok(['127.0.0.1','localhost'].includes(db.hostname));assert.equal(db.pathname,'/postgres');
function sql(q){const x=spawnSync('psql',['-X','-At','-v','ON_ERROR_STOP=1','-h',db.hostname,'-p',db.port,'-U',decodeURIComponent(db.username),'-d','postgres','-c',q],{encoding:'utf8',env:{...process.env,PGPASSWORD:decodeURIComponent(db.password)}});assert.equal(x.status,0,'Local SQL assertion failed');return x.stdout.trim()}
assert.equal(sql("select marker from registry_private.v2_disposable_fixture"),'synthetic-rc1-v2');
async function api(path,method='GET',body,token=env.ANON_KEY){const r=await fetch(env.API_URL+path,{method,headers:{apikey:env.ANON_KEY,authorization:'Bearer '+token,'content-type':'application/json'},body:body===undefined?undefined:JSON.stringify(body),signal:AbortSignal.timeout(120000)});let data;try{data=await r.json()}catch{data=null}return {ok:r.ok,status:r.status,data}}
async function user(kind){const email='v2-manifest-'+kind+'@local.invalid',password='Synthetic-local-v2-only!7a';const s=await api('/auth/v1/signup','POST',{email,password});assert.ok(s.ok&&s.data?.user?.id,'Local signup failed '+kind);const l=await api('/auth/v1/token?grant_type=password','POST',{email,password});assert.ok(l.ok&&l.data?.access_token,'Local login failed '+kind);assert.match(s.data.user.id,/^[0-9a-f-]{36}$/i);const u=await api('/auth/v1/user','GET',undefined,l.data.access_token);assert.equal(u.data?.id,s.data.user.id);return {id:s.data.user.id,token:l.data.access_token}}


const [a,b,c,d,e]=await Promise.all(['owner','reviewer','supervisor','replacement','unrelated'].map(user));
for(const x of [a,b,c,d,e])sql("insert into registry_private.registration_administrators(user_id,active) values ('"+x.id+"',true)");
for(const x of [b,c])sql("insert into registry_private.identity_reviewer_grants(user_id,granted_by) values ('"+x.id+"','"+a.id+"')");
for(const x of [b,c])sql("insert into registry_private.v2_batch_supervisor_grants(user_id,granted_by) values ('"+x.id+"','"+a.id+"')");
const raw=Buffer.from('first_name,last_name,parish,service_year,ministry,notes\r\nSignedManifest,FixtureOnly,Synthetic QA,2026,Mother Butler Guild,"quoted, text"\r\nSignedManifest,FixtureOnly,Synthetic QA,2026,Ministry of Liturgical Music,"line one\nline two"\r\nSignedResume,OtherFixture,Synthetic QA,2026,Mother Butler Guild,\r\n','utf8');
const file=process.env.RUNNER_TEMP+'/v2-synthetic-manifest-'+randomUUID()+'.csv';
fs.writeFileSync(file,raw,{mode:0o600,flag:'wx'});
let parsed;
try{
 const p=spawnSync('python3',['scripts/qa/rc1-v2-fixture-csv.py',file],{encoding:'utf8'});assert.equal(p.status,0,'Trusted fixture parser failed');parsed=JSON.parse(p.stdout);
}finally{fs.unlinkSync(file)}
assert.equal(parsed.bytes_hex,raw.toString('hex'));
assert.equal(parsed.rows.length,3);assert.equal(parsed.rows[1].notes,'line one\nline two');
const data=Buffer.from(JSON.stringify(parsed.rows),'utf8').toString('hex');
const mid=sql("select registry_private.v2_issue_fixture_csv_manifest('"+a.id+"','signed-manifest.csv',decode('"+parsed.bytes_hex+"','hex'),convert_from(decode('"+data+"','hex'),'UTF8')::jsonb)");
assert.match(mid,/^[0-9a-f-]{36}$/i);
assert.equal(sql("select file_sha256 from registry_private.v2_csv_manifests where id='"+mid+"'"),createHash('sha256').update(raw).digest('hex'));
const call=(u,n,p)=>api('/rest/v1/rpc/'+n,'POST',p,u?.token||env.ANON_KEY);
const ok=async(u,n,p)=>{const r=await call(u,n,p);assert.ok(r.ok,n+' HTTP '+r.status+' SQLSTATE '+r.data?.code);return r.data};
const denied=async(u,n,p,code='42501')=>{const r=await call(u,n,p);assert.equal(r.ok,false,n+' unexpectedly allowed');assert.equal(r.data?.code,code);assert.ok((code==='42501'?[401,403]:[400]).includes(r.status))};
const chunk={p_request_id:randomUUID(),p_manifest_id:mid,p_row_numbers:[1,2]};
await denied(a,'registry_submit_batch_v2',{p_request_id:randomUUID(),p_file_hash:'a'.repeat(64),p_file_name:'fake.csv',p_row_count:1,p_rows:[]});
await denied(e,'registry_submit_manifest_chunk_v2',chunk);
await denied(null,'registry_submit_manifest_chunk_v2',chunk);
assert.equal((await ok(e,'registry_get_manifest_v2',{p_manifest_id:mid})).status,'not_found');
const [first,replay]=await Promise.all([ok(a,'registry_submit_manifest_chunk_v2',chunk),ok(a,'registry_submit_manifest_chunk_v2',chunk)]);
assert.deepEqual(first,replay);assert.deepEqual(first.rows.map(r=>r.outcome.status),['created','review_required']);
const count=()=>sql("select count(*) from registry_private.v2_import_rows r join registry_private.v2_csv_manifests m on m.batch_id=r.batch_id where m.id='"+mid+"'");
assert.equal(count(),'2');
console.log('PASS SIGNED MANIFEST: real signed owner scope, old RPC denied, byte-bound fixture, concurrent exact retry commits once');
const request={p_request_id:randomUUID(),p_manifest_id:mid,p_new_owner:d.id,p_reason:'Synthetic incomplete batch recovery after owner access is revoked.'};
await denied(b,'registry_request_batch_recovery_v2',request);
sql("update registry_private.registration_administrators set active=false,revoked_at=now() where user_id='"+a.id+"'");
await denied(a,'registry_submit_manifest_chunk_v2',chunk);
const req=await ok(b,'registry_request_batch_recovery_v2',request);
assert.equal(req.status,'pending');
const approval={p_request_id:randomUUID(),p_recovery_id:req.recovery_id,p_reason:'Independent synthetic supervisor confirmed recovery eligibility.'};
await denied(b,'registry_approve_batch_recovery_v2',approval);
await denied(d,'registry_approve_batch_recovery_v2',approval);
const done=await ok(c,'registry_approve_batch_recovery_v2',approval);assert.equal(done.status,'transferred');assert.equal(count(),'2');
assert.deepEqual(await ok(c,'registry_approve_batch_recovery_v2',approval),done);
const completed=await ok(d,'registry_submit_manifest_chunk_v2',{p_request_id:randomUUID(),p_manifest_id:mid,p_row_numbers:[1,2,3]});
assert.equal(completed.summary.status,'completed');assert.equal(completed.summary.created,2);assert.equal(count(),'3');
sql("update registry_private.registration_administrators set active=true,revoked_at=null where user_id='"+a.id+"'");
assert.equal((await ok(a,'registry_get_manifest_v2',{p_manifest_id:mid})).status,'not_found');
await denied(a,'registry_submit_manifest_chunk_v2',chunk);
console.log('PASS SIGNED MANIFEST: independent recovery, former owner denied, prior source-row outcomes preserved, replacement resumes once');
