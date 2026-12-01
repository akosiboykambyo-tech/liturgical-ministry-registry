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
async function user(kind){const email='v2-exceptions-'+kind+'@local.invalid',password='Synthetic-local-v2-only!7a';const s=await api('/auth/v1/signup','POST',{email,password});assert.ok(s.ok&&s.data?.user?.id,'Local signup failed '+kind);const l=await api('/auth/v1/token?grant_type=password','POST',{email,password});assert.ok(l.ok&&l.data?.access_token,'Local login failed '+kind);assert.match(s.data.user.id,/^[0-9a-f-]{36}$/i);const u=await api('/auth/v1/user','GET',undefined,l.data.access_token);assert.equal(u.data?.id,s.data.user.id);return {id:s.data.user.id,token:l.data.access_token}}



const [a,b,c,d,e,f]=await Promise.all(['owner','reviewer','supervisor','replacement','unrelated','ordinary'].map(user));
for(const x of [a,b,c,d,e])sql("insert into registry_private.registration_administrators(user_id,active) values ('"+x.id+"',true)");
for(const x of [a,b,c])sql("insert into registry_private.identity_reviewer_grants(user_id,granted_by) values ('"+x.id+"','"+(x===a?b.id:a.id)+"')");
sql("insert into registry_private.v2_legacy_supervisor_grants(user_id,granted_by) values ('"+c.id+"','"+a.id+"')");
sql("insert into registry_private.v2_batch_supervisor_grants(user_id,granted_by) values ('"+c.id+"','"+a.id+"')");
const call=(u,n,p={})=>api('/rest/v1/rpc/'+n,'POST',p,u?.token||env.ANON_KEY);
const ok=async(u,n,p={})=>{const r=await call(u,n,p);assert.ok(r.ok,n+' HTTP '+r.status+' '+r.data?.code);return r.data};
const deny=async(u,n,p={})=>{const r=await call(u,n,p);assert.equal(r.ok,false,n+' unexpectedly permitted');assert.equal(r.data?.code,'42501')};
assert.deepEqual(await ok(e,'registry_get_review_capabilities_v2'),{reviewer:false,legacy_supervisor:false,batch_supervisor:false});
assert.deepEqual(await ok(c,'registry_get_review_capabilities_v2'),{reviewer:true,legacy_supervisor:true,batch_supervisor:true});
for(const name of ['registry_list_legacy_escalations_v2','registry_list_recoverable_manifests_v2','registry_list_batch_recoveries_v2']){
 await deny(e,name);await deny(f,name);await deny(null,name);
}
await deny(f,'registry_get_review_capabilities_v2');
const p={first_name:'ExceptionLegacy',last_name:'SyntheticOnly',parish:'QA parish',service_year:2026,ministries:['Mother Butler Guild']};
const member=await ok(a,'registry_submit_registration_v2',{p_request_id:randomUUID(),p_data:p});
assert.equal(member.status,'created');assert.match(member.member_id,/^[0-9a-f-]{36}$/i);
const flag=sql("insert into public.duplicate_flags(existing_member_id,incoming_data,resolved) values ('"+member.member_id+"','"+JSON.stringify(p)+"'::jsonb,false) returning id").split('\n')[0];
assert.match(flag,/^[0-9a-f-]{36}$/i);
const adopted=await ok(a,'registry_adopt_legacy_duplicate_v2',{p_request_id:randomUUID(),p_flag_id:flag});assert.equal(adopted.status,'review_required');
const esc=await ok(b,'registry_escalate_legacy_case_v2',{p_request_id:randomUUID(),p_case_id:adopted.case_id,p_expected_version:adopted.version,p_reason:'Synthetic historical source requires independent supervised hold.'});
assert.equal(esc.status,'awaiting_supervisor');
const find=(rows,key,id)=>rows.find(x=>x[key]===id);
assert.equal(find(await ok(a,'registry_list_legacy_escalations_v2'),'escalation_id',esc.escalation_id),undefined);
assert.equal(find(await ok(b,'registry_list_legacy_escalations_v2'),'escalation_id',esc.escalation_id).can_supervise,false);
assert.equal(find(await ok(c,'registry_list_legacy_escalations_v2'),'escalation_id',esc.escalation_id).can_supervise,true);
assert.equal((await ok(c,'registry_supervise_legacy_case_v2',{p_request_id:randomUUID(),p_escalation_id:esc.escalation_id,p_reason:'Independent synthetic supervisor confirms hold only.'})).status,'supervised_hold');
assert.equal(sql("select resolved from public.duplicate_flags where id='"+flag+"'"),'f');
console.log('PASS APPLICATION EXCEPTIONS: signed legacy adoption, scoped escalation queues and independent supervised hold; original flag unchanged');
const raw=Buffer.from('synthetic exception manifest bytes');
const rows=Buffer.from(JSON.stringify([p]));
const mid=sql("select registry_private.v2_issue_fixture_csv_manifest('"+a.id+"','exception-fixture.csv',decode('"+raw.toString('hex')+"','hex'),convert_from(decode('"+rows.toString('hex')+"','hex'),'UTF8')::jsonb)");
assert.match(mid,/^[0-9a-f-]{36}$/i);
assert.equal(find(await ok(b,'registry_list_recoverable_manifests_v2'),'manifest_id',mid),undefined);
sql("update registry_private.registration_administrators set active=false,revoked_at=now() where user_id='"+a.id+"'");
const eligible=find(await ok(b,'registry_list_recoverable_manifests_v2'),'manifest_id',mid);
assert.ok(eligible);assert.equal(eligible.file_name,undefined);assert.equal(eligible.payload,undefined);
const req=await ok(b,'registry_request_batch_recovery_v2',{p_request_id:randomUUID(),p_manifest_id:mid,p_new_owner:d.id,p_reason:'Synthetic owner access revoked, incomplete manifest requires recovery.'});
assert.equal(req.status,'pending');
assert.equal(find(await ok(b,'registry_list_recoverable_manifests_v2'),'manifest_id',mid),undefined);
const own=find(await ok(b,'registry_list_batch_recoveries_v2'),'recovery_id',req.recovery_id);
assert.ok(own);assert.equal(own.can_approve,false);assert.equal(own.new_owner,d.id);
const supervision=find(await ok(c,'registry_list_batch_recoveries_v2'),'recovery_id',req.recovery_id);
assert.equal(supervision.can_approve,true);assert.equal(supervision.old_owner,a.id);assert.equal(supervision.new_owner,d.id);
const result=await ok(c,'registry_approve_batch_recovery_v2',{p_request_id:randomUUID(),p_recovery_id:req.recovery_id,p_reason:'Synthetic independent supervisor verifies replacement authorization.'});
assert.equal(result.status,'transferred');
assert.equal((await ok(d,'registry_get_manifest_v2',{p_manifest_id:mid})).status,'found');
sql("update registry_private.v2_batch_supervisor_grants set active=false,revoked_at=now() where user_id='"+c.id+"'");
assert.equal((await ok(c,'registry_get_review_capabilities_v2')).batch_supervisor,false);
assert.equal(find(await ok(c,'registry_list_batch_recoveries_v2'),'recovery_id',req.recovery_id),undefined);
console.log('PASS APPLICATION EXCEPTIONS: owner-loss discovery, independent recovery context, reassignment and immediate supervisor revocation');
