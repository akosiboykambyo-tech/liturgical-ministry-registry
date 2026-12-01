// Disposable local Supabase only. No real member data or external credentials.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import {randomUUID} from 'node:crypto';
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
async function user(kind){const email='v2-hardening-'+kind+'@local.invalid',password='Synthetic-local-v2-only!7a';const s=await api('/auth/v1/signup','POST',{email,password});assert.ok(s.ok&&s.data?.user?.id,'Local signup failed '+kind);const l=await api('/auth/v1/token?grant_type=password','POST',{email,password});assert.ok(l.ok&&l.data?.access_token,'Local login failed '+kind);assert.match(s.data.user.id,/^[0-9a-f-]{36}$/i);const u=await api('/auth/v1/user','GET',undefined,l.data.access_token);assert.equal(u.data?.id,s.data.user.id);return {id:s.data.user.id,token:l.data.access_token}}

const [a,b,c,d]=await Promise.all(['submitter','reviewer','unrelated-admin','ordinary'].map(user));
for(const x of [a,b,c])sql("insert into registry_private.registration_administrators(user_id,active) values ('"+x.id+"',true)");
for(const x of [a,b])sql("insert into registry_private.identity_reviewer_grants(user_id,granted_by) values ('"+x.id+"','"+(x===a?b.id:a.id)+"')");
const call=(u,n,p)=>api('/rest/v1/rpc/'+n,'POST',p,u?.token||env.ANON_KEY);
const ok=async(u,n,p)=>{const r=await call(u,n,p);assert.ok(r.ok,n+' HTTP '+r.status+' SQLSTATE '+(r.data?.code||'unknown'));return r.data};
const denied=async(u,n,p,code='42501')=>{const r=await call(u,n,p);assert.equal(r.ok,false,n+' unexpectedly allowed');assert.equal(r.data?.code,code,n+' incorrect rejection SQLSTATE '+r.data?.code);assert.ok((code==='42501'?[401,403]:[400]).includes(r.status),n+' unexpected HTTP '+r.status);return r};
const p={first_name:'HardenedSigned',last_name:'EvidenceFixture',parish:'QA parish',ministries:['Mother Butler Guild'],service_year:2026};
const first=await ok(a,'registry_submit_registration_v2',{p_request_id:randomUUID(),p_data:p});
assert.equal(first.status,'created');
const m=first.member_id;assert.match(m,/^[0-9a-f-]{36}$/i);
const assignment=sql("select id from public.member_ministries where member_id='"+m+"'");assert.match(assignment,/^[0-9a-f-]{36}$/i);
sql("update public.member_ministries set status='New',start_date='2026-01-01',expiration_date='2027-01-01',document_url='qa-only/signed-reference.pdf' where id='"+assignment+"'");
const submitted=await ok(a,'registry_submit_registration_v2',{p_request_id:randomUUID(),p_data:{...p,ministries:['Ministry of Liturgical Music']}});
assert.equal(submitted.status,'review_required');
const id=submitted.case_id,v=submitted.version,detail={p_case_id:id},opts={p_case_id:id,p_expected_version:v};
assert.equal((await ok(c,'registry_get_identity_review_v2',detail)).status,'not_found');
assert.equal((await ok(a,'registry_get_identity_review_v2',detail)).candidates,undefined);
assert.ok((await ok(b,'registry_get_identity_review_v2',detail)).candidates.length>0);
await denied(c,'registry_get_review_evidence_options_v2',opts);
await denied(a,'registry_get_review_evidence_options_v2',opts);
await denied(d,'registry_get_identity_review_v2',detail);
console.log('PASS HARDENED SIGNED: case read scoping, submitter minimization and independent evidence visibility');
const req={p_request_id:randomUUID(),p_case_id:id,p_expected_version:v,p_decision:'same_person',p_target_candidate_id:m,p_reason:'Existing verified synthetic evidence reviewed.'};
const count=()=>sql("select json_build_object('m',(select count(*) from public.members),'mm',(select count(*) from public.member_ministries),'e',(select count(*) from registry_private.v2_review_evidence),'a',(select count(*) from public.audit_logs),'r',(select count(*) from registry_private.registration_requests),'v',(select version from registry_private.identity_review_cases where id='"+id+"'))");
let before=count();
await denied(b,'registry_resolve_identity_review_v2',req);
await denied(a,'registry_resolve_identity_review_with_evidence_v2',{...req,p_evidence:null});
await denied(b,'registry_resolve_identity_review_with_evidence_v2',{...req,p_evidence:null},'22023');
assert.equal(count(),before);
const options=await ok(b,'registry_get_review_evidence_options_v2',opts);
const chosen=options.options.find(x=>x.assignment_id===assignment);assert.ok(chosen);
const evidence=[{member_id:chosen.member_id,assignment_id:chosen.assignment_id,fingerprint:chosen.fingerprint,disposition:'same_person'}];
await denied(b,'registry_resolve_identity_review_with_evidence_v2',{...req,p_evidence:[{...evidence[0],fingerprint:'0'.repeat(64)}]},'22023');
assert.equal(count(),before);
const direct=await api('/rest/v1/members?id=eq.'+m,'PATCH',{notes:'direct bypass'},a.token);
assert.equal(direct.status,403);assert.equal(direct.data?.code,'42501');
const del=await api('/rest/v1/members?id=eq.'+m,'DELETE',undefined,a.token);
assert.equal(del.status,403);assert.equal(del.data?.code,'42501');
assert.equal(count(),before);
const done=await ok(b,'registry_resolve_identity_review_with_evidence_v2',{...req,p_evidence:evidence});
assert.equal(done.status,'resolved');assert.equal(done.member_id,m);
assert.deepEqual(await ok(b,'registry_resolve_identity_review_with_evidence_v2',{...req,p_evidence:evidence}),done);
assert.equal(sql("select count(*) from registry_private.v2_review_evidence where case_id='"+id+"'"),'1');
console.log('PASS HARDENED SIGNED: precise denial codes, zero-write invalid evidence, direct REST mutation denied, evidence-bound resolution and replay');
// JWT revocation and malformed-token checks are not a substitute for a full role parity audit.
sql("update registry_private.identity_reviewer_grants set active=false,revoked_at=now(),revoked_by='"+a.id+"' where user_id='"+b.id+"'");
await denied(b,'registry_get_review_evidence_options_v2',opts);
const malformed=await api('/rest/v1/rpc/registry_get_identity_review_v2','POST',detail,'not-a-valid-jwt');
assert.equal(malformed.status,401);
console.log('PASS HARDENED SIGNED: revoked reviewer denied with same token; malformed JWT rejected');
