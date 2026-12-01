// Independent synthetic recovery across fresh Supabase clusters.
// Uses only ephemeral CI-generated credentials and encrypted synthetic archives.
// No live backup, remote service, or Production RTO claims.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import {spawnSync} from 'node:child_process';
import {randomBytes,createCipheriv,createDecipheriv,createHash} from 'node:crypto';
import {createClient} from '@supabase/supabase-js';
assert.equal(process.env.CI,'true');
const phase=process.argv[2];
assert.ok(['capture','restore'].includes(phase));
const vars=Object.fromEntries(fs.readFileSync(process.env.RC1_LOCAL_ENV,'utf8').split(/\r?\n/).filter(s=>/^[A-Z_]+=/u.test(s)).map(s=>{const i=s.indexOf('=');return [s.slice(0,i),s.slice(i+1).replace(/^["']|["']$/g,'')]}));
assert.match(vars.API_URL,/^http:\/\/(?:127\.0\.0\.1|localhost):\d+$/);
const db=new URL(vars.DB_URL);
assert.ok(['localhost','127.0.0.1'].includes(db.hostname));
assert.equal(db.pathname,'/postgres');
const expectedContainer='supabase_db_rc1-independent-'+phase;
const list=spawnSync('docker',['ps','--filter','name=supabase_db_','--format','{{.Names}}'],{encoding:'utf8'});
assert.equal(list.status,0);
assert.deepEqual(list.stdout.trim().split(/\r?\n/),[expectedContainer]);
const prefix=['exec','-i','-e','PGPASSWORD=postgres',expectedContainer];
function pg(args,input){
 const r=spawnSync('docker',[...prefix,...args],{input,maxBuffer:32*1024*1024});
 if(r.status!==0)throw Error('Independent local PostgreSQL command failed: '+String(r.stderr).split('\n')[0].slice(0,300));
 return r.stdout;
}
function sql(q){return pg(['psql','-X','-qAt','-v','ON_ERROR_STOP=1','-U','supabase_admin','-d','postgres','-c',q]).toString().trim();}
assert.equal(sql('select current_user||\':\'||rolsuper::text from pg_roles where rolname=current_user'),'supabase_admin:true');
assert.equal(sql("select marker from registry_private.v2_disposable_fixture"),"synthetic-rc1-independent-"+phase);
assert.match(sql('show server_version_num'),/^17\d{4}$/);
const cluster=sql('select system_identifier::text from pg_control_system()');
assert.match(cluster,/^\d+$/);
const opts={auth:{persistSession:false,autoRefreshToken:false,detectSessionInUrl:false}};
const service=createClient(vars.API_URL,vars.SERVICE_ROLE_KEY,opts);
const anon=()=>createClient(vars.API_URL,vars.ANON_KEY,opts);
const email='independent-recovery@rc1-local-only.invalid';
const formerEmail='independent-former@rc1-local-only.invalid';
const password='Synthetic-Independent-Recovery!97A';
const bucket='member-documents', object='attachments/91000000-0000-4000-8000-000000000001.pdf';
const tables=['auth.users','auth.identities','registry_private.registration_administrators','public.members','public.member_ministries','public.audit_logs','public.duplicate_flags','public.import_batches','public.certificate_downloads'];
const digest=x=>createHash('sha256').update(x).digest('hex');
function snapshot(){
 return Object.fromEntries(tables.map(t=>[t,sql("SELECT count(*)::text||':'||md5(coalesce(string_agg(md5(to_jsonb(x)::text),',' ORDER BY md5(to_jsonb(x)::text)),'')) FROM "+t+" x")]));
}
function policySnapshot(){
 return sql("SELECT md5(coalesce(string_agg(to_jsonb(p)::text,',' ORDER BY schemaname,tablename,policyname),'')) FROM pg_policies p WHERE schemaname IN ('public','registry_private','storage')");
}
function accessSnapshot(){
 return sql("SELECT md5(string_agg(r.rolname||':'||n.nspname||'.'||c.relname||':'||p.privilege||':'||has_table_privilege(r.oid,c.oid,p.privilege)::text,',' ORDER BY r.rolname,n.nspname,c.relname,p.privilege)) FROM pg_class c JOIN pg_namespace n ON n.oid=c.relnamespace CROSS JOIN pg_roles r CROSS JOIN unnest(ARRAY['SELECT','INSERT','UPDATE','DELETE','TRUNCATE','TRIGGER','REFERENCES','MAINTAIN']) p(privilege) WHERE n.nspname IN ('public','registry_private') AND c.relkind='r' AND c.relname<>'v2_disposable_fixture' AND r.rolname IN ('anon','authenticated','service_role')");
}
const archive=process.env.RC1_ARCHIVE, keyfile=process.env.RC1_ARCHIVE_KEY;
assert.ok(archive&&keyfile);
async function login(address){
 const c=anon();
 const {data,error}=await c.auth.signInWithPassword({email:address,password});
 assert.ifError(error);assert.ok(data.user?.id&&data.session?.access_token);
 return {client:c,id:data.user.id};
}
async function verifyAccess(uid,formerUid,mid,expectedHash){
 const active=await login(email),former=await login(formerEmail);
 assert.equal(active.id,uid);assert.equal(former.id,formerUid);
 const admin=await active.client.rpc('registration_is_admin');
 assert.ifError(admin.error);assert.equal(admin.data,true);
 const revoked=await former.client.rpc('registration_is_admin');
 assert.ifError(revoked.error);assert.equal(revoked.data,false);
 const member=await active.client.from('members').select('id,uid').eq('id',mid).single();
 assert.ifError(member.error);assert.equal(member.data.id,mid);
 const denied=await former.client.from('members').select('id').eq('id',mid);
 assert.ok(denied.error||denied.data.length===0,'Former Registry record read');
 const bytes=await active.client.storage.from(bucket).download(object);
 assert.ifError(bytes.error);assert.equal(digest(Buffer.from(await bytes.data.arrayBuffer())),expectedHash);
 const formerBytes=await former.client.storage.from(bucket).download(object);
 assert.ok(formerBytes.error,'Former Registry private file read');
 const publicRead=await fetch(vars.API_URL+'/storage/v1/object/public/'+bucket+'/'+object);
 assert.equal(publicRead.ok,false);
 const b=await service.storage.getBucket(bucket);
 assert.ifError(b.error);assert.equal(b.data.public,false);
}
if(phase==='capture'){
 assert.equal(sql('select count(*) from auth.users'),'0');
 for(const address of [email,formerEmail]){
  const r=await anon().auth.signUp({email:address,password});
  assert.ifError(r.error);assert.ok(r.data.user?.id);
 }
 const active=await login(email),former=await login(formerEmail);
 const uid=active.id,formerUid=former.id;
 for(const id of [uid,formerUid])assert.match(id,/^[a-f0-9-]{36}$/i);
 sql("insert into registry_private.registration_administrators(user_id,active,revoked_at) values ('"+uid+"',true,null),('"+formerUid+"',false,now())");
 const mid=sql("insert into public.members(first_name,last_name,parish,ministries,service_year) values ('Independent','RecoveryFixture','Synthetic Parish',ARRAY['Mother Butler Guild'],2026) returning id");
 assert.match(mid,/^[a-f0-9-]{36}$/i);
 const assignment=sql("insert into public.member_ministries(member_id,ministry,status,start_date,expiration_date,document_url,document_uploaded_at) values ('"+mid+"','Mother Butler Guild','New',date '2026-12-01',date '2027-12-01','"+object+"',now()) returning id");
 assert.match(assignment,/^[a-f0-9-]{36}$/i);
 sql("select registry_private.registry_sync_member_mirror_v1('"+mid+"')");
 sql("insert into public.certificate_downloads(member_id,member_ministry_id,ministry,download_count) values ('"+mid+"','"+assignment+"','Mother Butler Guild',2)");
 sql("insert into public.duplicate_flags(existing_member_id,incoming_data,resolved) values ('"+mid+"','{\"source\":\"synthetic historical flag\"}',false)");
 sql("insert into public.import_batches(file_hash,file_name,row_count,unique_inserted,duplicates_routed,status,completed_at) values (repeat('b',64),'synthetic-recovery.csv',1,1,0,'completed',now())");
 const created=await service.storage.createBucket(bucket,{public:false,fileSizeLimit:5*1024*1024,allowedMimeTypes:['application/pdf','image/jpeg','image/png']});
 assert.ifError(created.error);
 const uploaded=await service.storage.from(bucket).upload(object,Buffer.from('%PDF-1.4\nSynthetic independent recovery evidence\n%%EOF\n'),{contentType:'application/pdf',upsert:false});
 assert.ifError(uploaded.error);
 const download=await service.storage.from(bucket).download(object);
 assert.ifError(download.error);
 const bytes=Buffer.from(await download.data.arrayBuffer());
 const hash=digest(bytes);
 await verifyAccess(uid,formerUid,mid,hash);
 // After the final source login, fingerprint and capture exact business/Auth rows.
 const before=snapshot();
 for(const t of tables)assert.ok(Number(before[t].split(':')[0])>0,t+' must be populated');
 const policy=policySnapshot(),acl=accessSnapshot();
 const dump=pg(['pg_dump','-U','supabase_admin','-d','postgres','--format=custom','--data-only',...tables.map(t=>'--table='+t)]);
 assert.ok(dump.length>0);assert.deepEqual(snapshot(),before);
 const payload=Buffer.from(JSON.stringify({cluster,uid,formerUid,mid,assignment,before,policy,acl,dump:dump.toString('base64'),bytes:bytes.toString('base64'),hash,createdAt:new Date().toISOString()}));
 const key=randomBytes(32),iv=randomBytes(12),cipher=createCipheriv('aes-256-gcm',key,iv);
 const encrypted=Buffer.concat([cipher.update(payload),cipher.final()]);
 fs.writeFileSync(keyfile,key,{mode:0o600,flag:'wx'});
 fs.writeFileSync(archive,Buffer.concat([iv,cipher.getAuthTag(),encrypted]),{mode:0o600,flag:'wx'});
 console.log('PASS INDEPENDENT CAPTURE: encrypted AES-256-GCM archive of nine populated relational tables, Auth credentials and private document bytes; source unchanged');
}else{
 assert.ok(tables.every(t=>sql('select count(*) from '+t)==='0'),'Target must be empty before restore');
 const started=Date.now();
 const key=fs.readFileSync(keyfile),enc=fs.readFileSync(archive);
 assert.equal(key.length,32);assert.ok(enc.length>28);
 function decode(input){
  const decipher=createDecipheriv('aes-256-gcm',key,input.subarray(0,12));
  decipher.setAuthTag(input.subarray(12,28));
  return Buffer.concat([decipher.update(input.subarray(28)),decipher.final()]);
 }
 const tampered=Buffer.from(enc);tampered[tampered.length-1]^=1;
 assert.throws(()=>decode(tampered),'Altered archive must fail authentication');
 const payload=JSON.parse(decode(enc).toString('utf8'));
 assert.notEqual(cluster,payload.cluster,'Recovery must use independently initialized cluster');
 assert.equal(policySnapshot(),payload.policy,'Destination RLS policy drift');
 assert.equal(accessSnapshot(),payload.acl,'Destination API privilege drift');
 // Data only into empty exact pre-installed schema. The superuser is the
 // throwaway platform owner. Suppress UID/audit regeneration during replay,
 // never disable constraints or triggers in a live environment.
 pg(['pg_restore','-U','supabase_admin','-d','postgres','--data-only','--disable-triggers','--exit-on-error','--single-transaction'],Buffer.from(payload.dump,'base64'));
 assert.deepEqual(snapshot(),payload.before,'Recovered relational/Auth records differ');
 assert.equal(sql("select count(*) from pg_trigger t join pg_class c on c.oid=t.tgrelid join pg_namespace n on n.oid=c.relnamespace where n.nspname in ('public','registry_private','auth') and t.tgenabled='D'"),'0','Disabled trigger remains');
 const created=await service.storage.createBucket(bucket,{public:false,fileSizeLimit:5*1024*1024,allowedMimeTypes:['application/pdf','image/jpeg','image/png']});
 assert.ifError(created.error);
 const bytes=Buffer.from(payload.bytes,'base64');
 assert.equal(digest(bytes),payload.hash);
 const uploaded=await service.storage.from(bucket).upload(object,bytes,{contentType:'application/pdf',upsert:false});
 assert.ifError(uploaded.error);
 assert.equal(sql("select document_url from public.member_ministries where id='"+payload.assignment+"'"),object);
 await verifyAccess(payload.uid,payload.formerUid,payload.mid,payload.hash);
 assert.equal(policySnapshot(),payload.policy);assert.equal(accessSnapshot(),payload.acl);
 console.log(JSON.stringify({status:'PASS INDEPENDENT SYNTHETIC RECOVERY',tables_verified:tables.length,distinct_cluster:true,authenticated_archive:true,actual_fresh_login:true,former_role_denied:true,private_bytes_verified:true,restore_seconds:(Date.now()-started)/1000,scope:'synthetic independent local clusters; not full Production archive or operational RTO/RPO'}));
}
