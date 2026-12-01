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
async function user(kind){const email='v2-'+kind+'@local.invalid',password='Synthetic-local-v2-only!7a';const s=await api('/auth/v1/signup','POST',{email,password});assert.ok(s.ok&&s.data?.user?.id,'Local signup failed '+kind);const l=await api('/auth/v1/token?grant_type=password','POST',{email,password});assert.ok(l.ok&&l.data?.access_token,'Local login failed '+kind);assert.match(s.data.user.id,/^[0-9a-f-]{36}$/i);const u=await api('/auth/v1/user','GET',undefined,l.data.access_token);assert.equal(u.data?.id,s.data.user.id);return {id:s.data.user.id,token:l.data.access_token}}
const [a,b,c,ordinary,cowl,curia]=await Promise.all(['admin','reviewer','second-reviewer','ordinary','cowl','curia'].map(user));
for(const x of [a,b,c])sql("insert into registry_private.registration_administrators(user_id,active) values ('"+x.id+"',true)");
for(const x of [a,b,c])sql("insert into registry_private.identity_reviewer_grants(user_id,granted_by) values ('"+x.id+"','"+(x===a?b.id:a.id)+"')");
const call=(u,n,p)=>api('/rest/v1/rpc/'+n,'POST',p,u?.token||env.ANON_KEY);
const ok=async(u,n,p)=>{const r=await call(u,n,p);assert.ok(r.ok,n+' failed HTTP '+r.status+' SQLSTATE '+(r.data?.code||'unknown'));return r.data};
const deny=async(u,n,p)=>{const r=await call(u,n,p);assert.equal(r.ok,false,n+' unexpectedly allowed');return r};
const member=(first_name,last_name,parish='Synthetic A',ministries=['Mother Butler Guild'])=>({first_name,last_name,parish,service_year:2026,ministries});
const create=(u,p,k=randomUUID())=>ok(u,'registry_submit_registration_v2',{p_request_id:k,p_data:p});
const reason='Existing synthetic evidence independently reviewed.';
const decision=(id,version,d,target=null,k=randomUUID())=>({p_request_id:k,p_case_id:id,p_expected_version:version,p_decision:d,p_target_candidate_id:target,p_reason:reason});
const resolve=(u,id,v,d,target=null,k=randomUUID())=>ok(u,'registry_resolve_identity_review_v2',decision(id,v,d,target,k));
const state=()=>JSON.parse(sql("select json_build_object('m',(select count(*) from public.members),'mm',(select count(*) from public.member_ministries),'a',(select count(*) from public.audit_logs),'c',(select count(*) from registry_private.identity_review_cases),'r',(select count(*) from registry_private.registration_requests),'e',(select count(*) from registry_private.identity_review_events),'i',(select count(*) from public.import_batches),'p',(select count(*) from registry_private.identity_write_permits))"));
const payload=member('Mariana','Synthetic');
let before=state();
for(const x of [null,ordinary,cowl,curia]){await deny(x,'registry_submit_registration_v2',{p_request_id:randomUUID(),p_data:payload});await deny(x,'registry_list_identity_reviews_v2',{p_limit:10,p_after:null});await deny(x,'registry_submit_batch_v2',{p_request_id:randomUUID(),p_file_hash:'a'.repeat(64),p_file_name:'test.csv',p_row_count:1,p_rows:[{row_number:1,data:payload}]})}
assert.deepEqual(state(),before);
console.log('PASS SIGNED: anonymous and three unauthorized signed users denied, zero writes (COWL/Curia labels only, no finance grants fixture).');
const k=randomUUID();const [x,y]=await Promise.all([create(a,payload,k),create(a,payload,k)]);assert.deepEqual(x,y);assert.equal(x.status,'created');assert.equal(state().m,1);
const direct=await api('/rest/v1/members','POST',payload,a.token);assert.equal(direct.ok,false);assert.equal(state().m,1);
await deny(a,'registry_admin_member_write_v1',{p_action:'create',p_data:payload});
const coll=await create(a,{...payload,parish:'Synthetic B'});assert.equal(coll.status,'review_required');
await deny(a,'registry_resolve_identity_review_v2',decision(coll.case_id,1,'different_person'));
const contested=await Promise.all([call(b,'registry_resolve_identity_review_v2',decision(coll.case_id,1,'different_person')),call(c,'registry_resolve_identity_review_v2',decision(coll.case_id,1,'different_person'))]);
assert.equal(contested.filter(z=>z.ok&&z.data?.status==='resolved').length,1);assert.equal(contested.filter(z=>!z.ok).length,1);assert.equal(state().m,2);assert.equal(state().p,0);
console.log('PASS SIGNED: concurrent request replay and competing reviewer resolutions commit only once; direct and self-review bypass denied.');
const same=await create(a,{...payload,ministries:['Mother Butler Guild','Ministry of Liturgical Music']});assert.equal(same.status,'review_required');
const linked=await resolve(b,same.case_id,same.version,'same_person',x.member_id);assert.equal(linked.status,'resolved');assert.equal(state().m,2);assert.equal(state().mm,3);
const subject=await ok(a,'registry_get_identity_subject_v2',{p_member_id:x.member_id});
const change=await ok(a,'registry_submit_identity_change_v2',{p_request_id:randomUUID(),p_member_id:x.member_id,p_data:{first_name:'Mariane',last_name:subject.last_name,parish:subject.parish},p_expected_subject:subject});assert.equal(change.status,'review_required');
await deny(a,'registry_resolve_identity_review_v2',decision(change.case_id,change.version,'approve_identity_change'));
const approved=await resolve(b,change.case_id,change.version,'approve_identity_change');assert.equal(approved.status,'resolved');const now=await ok(a,'registry_get_identity_subject_v2',{p_member_id:x.member_id});assert.equal(now.uid,subject.uid);assert.equal(now.first_name,'Mariane');
const transfer=await ok(a,'registry_submit_identity_change_v2',{p_request_id:randomUUID(),p_member_id:x.member_id,p_data:{first_name:now.first_name,last_name:now.last_name,parish:'Synthetic C'},p_expected_subject:now});assert.equal(transfer.status,'referred');await deny(b,'registry_resolve_identity_review_v2',decision(transfer.case_id,transfer.version,'approve_identity_change'));
console.log('PASS SIGNED: same-person ministry link, independently approved correction, UID preservation and transfer refusal.');
const batchPayload=member('Roster','Example');const batchKey=randomUUID();const bp={p_request_id:batchKey,p_file_hash:'b'.repeat(64),p_file_name:'synthetic.csv',p_row_count:3,p_rows:[{row_number:1,data:batchPayload},{row_number:2,data:batchPayload},{row_number:3,data:{...batchPayload,ministries:['Unapproved']}}]};
const [batch1,batch2]=await Promise.all([ok(a,'registry_submit_batch_v2',bp),ok(a,'registry_submit_batch_v2',bp)]);assert.deepEqual(batch1,batch2);assert.deepEqual(batch1.rows.map(r=>r.outcome.status),['created','review_required','rejected']);assert.equal(batch1.summary.status,'completed');assert.equal((await ok(b,'registry_get_batch_outcome_v2',{p_batch_id:batch1.batch_id})).status,'not_found');assert.equal(state().i,1);
await deny(b,'registry_submit_batch_v2',{...bp,p_request_id:randomUUID()});
const batchReplay=await ok(a,'registry_submit_batch_v2',{...bp,p_request_id:randomUUID()});assert.deepEqual(batchReplay.rows,batch1.rows);
console.log('PASS SIGNED: concurrent CSV retries, durable mixed outcomes, file ownership and no duplicate grouping.');
const pending=await create(a,member('Roster','Example','Synthetic C'));before=state();
sql("update registry_private.identity_reviewer_grants set active=false,revoked_at=now(),revoked_by='"+a.id+"' where user_id='"+b.id+"'");
await deny(b,'registry_resolve_identity_review_v2',decision(pending.case_id,pending.version,'discard'));assert.deepEqual(state(),before);
sql("update registry_private.registration_administrators set active=false,revoked_at=now() where user_id='"+c.id+"'");
await deny(c,'registry_submit_registration_v2',{p_request_id:randomUUID(),p_data:member('Revoked','Example')});await deny(c,'registry_list_identity_reviews_v2',{p_limit:10,p_after:null});assert.deepEqual(state(),before);
console.log('PASS SIGNED: same previously issued JWT denied immediately after reviewer/admin revocation.');
// REST calls against private schema and direct mutation should not expose case records.
const hidden=await api('/rest/v1/identity_review_cases','GET',undefined,a.token);assert.equal(hidden.ok,false);
assert.equal(state().p,0);
console.log('PASS SIGNED: private review data unavailable through public REST table endpoint; no residual permits.');
