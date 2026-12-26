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
await check(await request('/bucket','POST',JSON.stringify({id:bucket,name:bucket,public:false}),env.SERVICE_ROLE_KEY,{'content-type':'application/json'}),'private synthetic bucket');
try{
 const first=Buffer.from('LMR disposable synthetic evidence version A','utf8');
 const replacement=Buffer.from('LMR disposable synthetic evidence version B','utf8');
 await upload(first);
 const original=await receipt();
 assert.equal(original.sha256,sha(first));
 assert.deepEqual(await receipt(),original);
 const unauthorized=await request('/object/authenticated/'+bucket+'/'+path,'GET',undefined,env.ANON_KEY);
 assert.ok(!unauthorized.ok,'Anonymous private object download unexpectedly succeeded');
 console.log('PASS STORAGE BYTE PROOF: authenticated private download, actual SHA-256 and stable metadata snapshot; anonymous access denied');
 // Deliberate replacement only inside the dedicated throwaway bucket, to prove
 // a matching path is insufficient. No SQL mutations to storage.*.
 await upload(replacement,true);
 const changed=await receipt();
 assert.equal(changed.sha256,sha(replacement));
 assert.notEqual(changed.sha256,original.sha256);
 console.log('PASS STORAGE BYTE PROOF: same path with changed bytes produces different digest');
 await check(await request('/object/'+bucket,'DELETE',JSON.stringify({prefixes:[path]}),env.SERVICE_ROLE_KEY,{'content-type':'application/json'}),'synthetic object delete');
 assert.equal(metadata(),null);
 await assert.rejects(receipt(),/Existing private object required/);
 console.log('PASS STORAGE BYTE PROOF: missing source fails closed');
}finally{
 await request('/object/'+bucket,'DELETE',JSON.stringify({prefixes:[path]}),env.SERVICE_ROLE_KEY,{'content-type':'application/json'});
 await request('/bucket/'+bucket,'DELETE');
}
console.log('Storage proof only: no production document authenticity, human identity interpretation, atomic database/Storage commitment or operational evidence receipt authority claimed.');
