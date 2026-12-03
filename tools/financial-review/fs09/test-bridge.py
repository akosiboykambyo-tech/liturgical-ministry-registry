"""Disposable-only integration fixture. All identities, receipts and amounts are synthetic."""
import os, subprocess, json, uuid, hashlib, hmac, secrets, time, concurrent.futures, datetime
assert os.environ['PGDATABASE']=='lmr_fs08_disposable' and os.environ['PGHOST'].startswith('/tmp/lmr-fs09-bridge.') and os.environ['PGPORT']=='55438'
P=['psql','-X','-qAt','-v','ON_ERROR_STOP=1','-h',os.environ['PGHOST'],'-p','55438','-d','lmr_fs08_disposable']; ADMIN=os.environ['PGUSER']; CLIENT='fs09_fixture'
I=str(uuid.uuid5(uuid.NAMESPACE_URL,'fs09bridge:institution')); S=str(uuid.uuid5(uuid.NAMESPACE_URL,'fs09bridge:scope')); T=str(uuid.uuid5(uuid.NAMESPACE_URL,'fs09bridge:other'))
SECRET=secrets.token_bytes(32)
def uid(s):return str(uuid.uuid5(uuid.NAMESPACE_URL,'fs09bridge:'+s))
ACT={n:uid(n) for n in ['maker','verifier','reviewer','reviewer2','issuer','observer']}; SID={n:uid('session:'+n) for n in ACT}
def lit(s):return "'"+str(s).replace("'","''")+"'"
def query(sql,actor=ADMIN,ok=True,reason=None):
 r=subprocess.run(P+['-U',actor,'-c',sql],capture_output=True,text=True,timeout=20)
 assert (r.returncode==0)==ok and (ok or reason is None or reason in r.stderr),(sql[:250],r.stdout,r.stderr)
 return r.stdout.strip() if ok else r.stderr.strip()
def eq(a,b):assert a==b,(a,b)
def ledger_rev():return int(query("select revision from finance_v2_review.institution where id='fixture'"))
def control_rev():return int(query('select revision from fs09_private.institution where id='+lit(I)))
def revisions():return ledger_rev(),control_rev()
def day():return query("select (clock_timestamp() at time zone 'Asia/Manila')::date")
N=0; C=0
def check(name,fn):
 global N
 fn();N+=1;print('PASS '+name,flush=True)
def legacy(a,action,p):
 global C
 C+=1
 return query('select finance_v2_review.execute_command('+','.join(map(lit,['fixture','parish','bridge-fixture-'+str(C)]))+','+str(ledger_rev())+','+lit(action)+','+lit(json.dumps(p))+'::jsonb)',a)
def proof(a,digest=None,ref=None):
 id=uid('legacy-proof:'+str(C)); legacy(a,'evidence',{'id':id,'digest':digest or hashlib.sha256(id.encode()).hexdigest(),'ref':ref or id});return id
def la(a,action,id,**p):return legacy(a,action,dict(p,id=id,evidence=proof(a)))
def auth(n,**kw):
 now=int(time.time());claims=dict(iss='urn:lmr:fs09:fixture',aud='lmr-finance-review',sub=ACT[n],sid=SID[n],institution=I,iat=now,exp=now+120,role='authenticated',anonymous=False);claims.update(kw);t=json.dumps(claims,sort_keys=True,separators=(',',':'));return t,hmac.new(SECRET,t.encode(),hashlib.sha256).hexdigest()
def fs09(n,action,p):
 t,m=auth(n); return json.loads(query('select fs09_api.execute('+','.join(map(lit,[t,m,I,S,str(uuid.uuid4())]))+','+str(control_rev())+','+lit(action)+','+lit(json.dumps(p))+'::jsonb)',CLIENT))
def seed():
 query('insert into fs09_private.fixture_key values(true,decode('+lit(SECRET.hex())+",'hex')); insert into fs09_private.institution(id) values("+lit(I)+'); insert into fs09_private.scope(i,s) values('+lit(I)+','+lit(S)+'),('+lit(I)+','+lit(T)+'); insert into fs09_private.principal(id) values '+','.join('('+lit(a)+')' for a in ACT.values())+'; insert into fs09_private.session(i,id,actor,expires) values '+','.join('('+','.join(map(lit,[I,SID[n],a]))+",clock_timestamp()+interval '1 hour')" for n,a in ACT.items()))
 caps={'maker':['stage','record','review'],'verifier':['verify'],'reviewer':['review'],'reviewer2':['review'],'observer':['report']}
 query('insert into fs09_private.grant_row values '+','.join('('+','.join(map(lit,[I,S,ACT[n],c]))+",clock_timestamp()+interval '1 hour',false)" for n,cs in caps.items() for c in cs))
 query('insert into fs09_private.appointment values('+','.join(map(lit,[I,S,ACT['issuer'],'direct_pay']))+",current_date-1,current_date+2,false)")
 query("insert into finance_v2_review.capability values('fixture','parish','maker','review',clock_timestamp()+interval '1 hour',false)")
seed()
def setup_doc(label,target,amount,legacy_amount=None):
 d=uid('doc:'+label);e=uid('evidence:'+label);raw=('synthetic verified direct pay '+label).encode(); digest=hashlib.sha256(raw).hexdigest(); ref='bridge-fixture:'+label
 data=dict(id=e,kind='direct_pay',target=target,amount=str(amount),issuer=ACT['issuer'],issued=day(),ref=ref,content_hex=raw.hex())
 fs09('maker','stage',data);fs09('verifier','verify',{k:v for k,v in data.items() if k!='content_hex'}|{'digest':digest});fs09('maker','record',dict(id=d,evidence=e,kind='direct_pay',target=target,amount=str(amount),issuer=ACT['issuer'],issued=day(),replaces=None))
 legacy('maker','document',dict(id=d,evidence=proof('maker',digest,ref),kind='direct_pay',target=target,amount=str(legacy_amount if legacy_amount is not None else amount),issuer='curia-fixture',issued=day()))
 return d
# Authorize a single 10,000-centavo commitment using inherited fixture commands.
b=uid('budget');rq=uid('requisition');ad=uid('authorize')
la('maker','budget',b,amount='10000',year=day()[:4]);la('checker','approve_budget',b);la('maker','request',rq,budget=b,amount='10000');la('checker','endorse',rq);la('maker','document',ad,kind='authorize',target=rq,amount='10000',issuer='curia-fixture',issued=day());la('reviewer','review_document',ad)
good=setup_doc('good',rq,2000);mismatch=setup_doc('mismatch',rq,1000,legacy_amount=1500);overspend=setup_doc('overspend',rq,10001);compete=setup_doc('compete',rq,3000);revoke=setup_doc('revoke',rq,1000);other=setup_doc('other',rq,1000)
# Install the bridge only after trusted synthetic setup, then shut both original write entrypoints.
subprocess.run(P+['-U',ADMIN,'-f','bridge.REVIEW-ONLY.sql'],check=True,stdout=subprocess.DEVNULL)
query('insert into fs09_private.ledger_scope_map values('+','.join(map(lit,[I,S,'fixture','parish']))+'); insert into fs09_private.ledger_actor_map values '+','.join('('+','.join(map(lit,[I,ACT[n],a]))+')' for n,a in [('maker','maker'),('verifier','checker'),('reviewer','reviewer'),('reviewer2','reviewer2'),('issuer','curia-fixture'),('observer','observer')]))
def bridge_sql(n,d,key=None,expected=None,s=S,token=None,reason='verified documentary direct pay'):
 t,m=token or auth(n);l,c=expected or revisions();return 'select fs09_api.apply_direct_pay('+','.join(map(lit,[t,m,I,s,key or str(uuid.uuid4())]))+','+str(l)+','+str(c)+','+lit(d)+','+lit(reason)+')'
def apply(n,d,ok=True,err=None,**kw):
 before=revisions();out=query(bridge_sql(n,d,**kw),CLIENT,ok,err)
 if not ok:eq(revisions(),before)
 return json.loads(out) if ok else out
def financial():return query("select actual||'|'||committed from finance_v2_review.budget where id="+lit(b))
def counts(d):return query('select (select count(*) from fs09_private.disposition where doc='+lit(d)+")||'|'||(select count(*) from finance_v2_review.direct_pay where id="+lit(d)+")||'|'||(select count(*) from fs09_private.ledger_apply_log where doc="+lit(d)+')')
check('raw FS08 write denied',lambda:query("select finance_v2_review.execute_command('fixture','parish','attack',0,'evidence','{}')",'maker',False,'permission denied'))
check('raw FS09 write denied',lambda:query("select fs09_api.execute('x','x',null,null,null,0,'decide','{}')",CLIENT,False,'permission denied'))
check('private bridge helper denied',lambda:query("select finance_v2_review.lock_for_fs09('fixture','parish','reviewer')",CLIENT,False,'permission denied'))
check('untrusted caller denied',lambda:query(bridge_sql('reviewer',good),'fs09_outsider',False,'permission denied'))
check('forged assertion denied',lambda:apply('reviewer',good,False,'invalid signature',token=(auth('reviewer')[0],'0'*64)))
check('wrong scope denied',lambda:apply('reviewer',good,False,'scope or capability denied',s=T))
check('observer cannot post',lambda:apply('observer',good,False,'scope or capability denied'))
check('self review denied',lambda:apply('maker',good,False,'independent document decision required'))
check('stale ledger revision denied',lambda:apply('reviewer',good,False,'stale bridge revision',expected=(ledger_rev()-1,control_rev())))
check('stale review revision denied',lambda:apply('reviewer',good,False,'stale bridge revision',expected=(ledger_rev(),control_rev()-1)))
def fails_atomic(doc,msg):
 a=financial();r=revisions();apply('reviewer',doc,False,msg);eq(counts(doc),'0|0|0');eq(financial(),a);eq(revisions(),r)
check('metadata mismatch rolls back review and ledger',lambda:fails_atomic(mismatch,'ledger documentary binding mismatch'))
check('overauthorization rolls back review and ledger',lambda:fails_atomic(overspend,'funding exceeds authorization'))
key=uid('apply-good')
def success():
 before=revisions();v=apply('reviewer',good,key=key);eq(v['ledger_revision'],before[0]+2);eq(v['review_revision'],before[1]+1);eq(v['amount'],'2000');eq(counts(good),'1|1|1');eq(financial(),'2000|8000');eq(v['financial_write'],False);eq(v['synthetic_ledger_write'],True);eq(query("select finance_v2_review.reconcile('fixture')"),'t')
check('atomic signed decision posts actual synthetic direct payment',success)
def replay():
 before=revisions();v=apply('reviewer',good,key=key,expected=(0,0));eq(v['amount'],'2000');eq(revisions(),before);eq(counts(good),'1|1|1');apply('reviewer',good,False,'bridge replay conflict',key=key,reason='different reason')
check('exact replay does not duplicate posting',replay)
check('new key cannot reapply accepted decision',lambda:apply('reviewer',good,False,'duplicate key'))
def race():
 before=revisions();cmds=[bridge_sql(n,compete,expected=before) for n in ['reviewer','reviewer2']]
 with concurrent.futures.ThreadPoolExecutor(2) as ex:
  rs=list(ex.map(lambda s:subprocess.run(P+['-U',CLIENT,'-c','begin; '+s+'; select pg_sleep(0.2); commit'],capture_output=True,text=True,timeout=15),cmds))
 eq(sorted(r.returncode for r in rs),[0,1]);assert 'stale bridge revision' in next(r.stderr for r in rs if r.returncode);eq(counts(compete),'1|1|1');eq(financial(),'5000|5000');eq(revisions(),(before[0]+2,before[1]+1));apply('reviewer2',compete,False,'duplicate key')
check('two independent connections competing for same decision',race)
def revoke_race():
 # Trusted test administrator holds the control institution row lock and revokes the session.
 before=revisions();admin=subprocess.Popen(P+['-U',ADMIN,'-c',"begin; select id from fs09_private.institution where id="+lit(I)+" for update; update fs09_private.session set revoked=true where id="+lit(SID['reviewer'])+"; select pg_sleep(2); commit"],stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=True)
 # Wait for admin transaction to enter pg_sleep (lock already held).
 end=time.monotonic()+5
 while time.monotonic()<end:
  if int(query("select count(*) from pg_stat_activity where pid<>pg_backend_pid() and wait_event='PgSleep' and query like '%update fs09_private.session%'"))>0:break
  time.sleep(.05)
 else:raise AssertionError('administrator lock not observed')
 sql=bridge_sql('reviewer',revoke,expected=before);client=subprocess.Popen(P+['-U',CLIENT,'-c',sql],stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=True)
 blocked=False;end=time.monotonic()+1.3
 while time.monotonic()<end:
  if int(query("select count(*) from pg_stat_activity where usename='fs09_fixture' and wait_event_type='Lock'"))>0:blocked=True;break
  time.sleep(.05)
 ao,ae=admin.communicate(timeout=10);co,ce=client.communicate(timeout=10);assert admin.returncode==0 and blocked and client.returncode!=0 and 'inactive session' in ce,(ao,ae,co,ce,blocked);eq(revisions(),before);eq(counts(revoke),'0|0|0');apply('reviewer',good,False,'inactive session',key=key)
check('session revocation while bridge waits and revoked replay',revoke_race)
otherkey=uid('apply-other')
check('remaining reviewer can apply another bound decision',lambda:apply('reviewer2',other,key=otherkey))
check('final normalized ledger reconciles',lambda:eq(query("select finance_v2_review.reconcile('fixture')"),'t'))
check('final budget reflects exact three applied documents',lambda:eq(financial(),'6000|4000'))
def expiry_race():
 before=revisions()
 query("update finance_v2_review.capability set expires=clock_timestamp()+interval '2 seconds' where actor='reviewer2' and cap='review'")
 admin=subprocess.Popen(P+['-U',ADMIN,'-c',"begin; select id from fs09_private.institution where id="+lit(I)+" for update; select pg_sleep(3); commit"],stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=True)
 end=time.monotonic()+4
 while time.monotonic()<end:
  if int(query("select count(*) from pg_stat_activity where pid<>pg_backend_pid() and wait_event='PgSleep' and query like '%select id from fs09_private.institution%'"))>0:break
  time.sleep(.05)
 else:raise AssertionError('administrator lock not observed')
 client=subprocess.Popen(P+['-U',CLIENT,'-c',bridge_sql('reviewer2',other,key=otherkey,expected=before)],stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=True)
 blocked=False;end=time.monotonic()+1.2
 while time.monotonic()<end:
  if int(query("select count(*) from pg_stat_activity where usename='fs09_fixture' and wait_event_type='Lock'"))>0:blocked=True;break
  time.sleep(.05)
 ao,ae=admin.communicate(timeout=10);co,ce=client.communicate(timeout=10)
 assert admin.returncode==0 and blocked and client.returncode!=0 and 'ledger capability denied' in ce,(ao,ae,co,ce,blocked)
 eq(revisions(),before);eq(financial(),'6000|4000')
 query("update finance_v2_review.capability set expires=clock_timestamp()+interval '1 hour' where actor='reviewer2' and cap='review'")
 apply('reviewer2',other,key=otherkey,expected=(0,0));eq(revisions(),before)
check('legacy grant expires while replay waits on control lock',expiry_race)
check('raw actor-parameter worker denied',lambda:query("select finance_v2_review.fs09_worker('reviewer','fixture','parish','forged',0,'evidence','{}')",CLIENT,False,'permission denied'))
check('raw finance table access denied',lambda:query('select * from finance_v2_review.direct_pay',CLIENT,False,'permission denied'))
check('bridge audit rows forced RLS',lambda:eq(query("select count(*) from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='fs09_private' and c.relname like 'ledger_%' and c.relkind='r' and not(c.relrowsecurity and c.relforcerowsecurity)"),'0'))
print('FS09 BRIDGE TOTAL NAMED CASES PASSED',N,flush=True)
print('FINAL ACTUAL|COMMITTED',financial(),flush=True)
