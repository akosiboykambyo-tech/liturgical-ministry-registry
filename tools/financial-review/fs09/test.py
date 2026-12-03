"""Synthetic FS-09 review-only tests. No Supabase network or real financial data."""
import os, subprocess, json, hashlib, hmac, time, uuid, datetime, secrets
assert os.environ.get('PGDATABASE')=='lmr_fs09_disposable' and os.environ.get('PGHOST','').startswith('/tmp/lmr-fs09-disposable.') and os.environ.get('PGPORT')=='55439'
ADMIN=os.environ['PGUSER']; P=['psql','-X','-qAt','-v','ON_ERROR_STOP=1','-h',os.environ['PGHOST'],'-p','55439','-d','lmr_fs09_disposable']
CLIENT='fs09_fixture'; SECRET=secrets.token_bytes(32)
def uid(label):return str(uuid.uuid5(uuid.NAMESPACE_URL,'lmr-fs09:'+label))
I=uid('institution'); J=uid('other-institution'); S=uid('parish-a'); T=uid('parish-b'); U=uid('other-scope')
ACT={n:uid(n) for n in ('maker','verifier','reviewer','reviewer2','issuer','manager','limited','observer','other','expiring','revoked','anonymous')}
SID={n:uid('session-'+n) for n in ACT}
C=0; N=0; counts={}
def lit(v):return "'"+str(v).replace("'","''")+"'"
def call(sql,actor=ADMIN,ok=True,reason=None):
 r=subprocess.run(P+['-U',actor,'-c',sql],capture_output=True,text=True,timeout=15)
 assert (r.returncode==0)==ok and (ok or not reason or reason in r.stderr),(sql[:300],r.stdout,r.stderr)
 return r.stdout.strip() if ok else r.stderr.strip()
def check(name,fn,group='security'):
 global N
 fn(); N+=1;counts[group]=counts.get(group,0)+1;print('PASS '+name,flush=True)
def eq(a,b):assert a==b,(a,b)
def day():return call("select fs09_private.manila_day(clock_timestamp())")
def before(days=1):return str(datetime.date.fromisoformat(day())-datetime.timedelta(days=days))
def rev(i=I):return int(call('select revision from fs09_private.institution where id='+lit(i)))
def sign(n,**over):
 now=int(time.time());c={'iss':'urn:lmr:fs09:fixture','aud':'lmr-finance-review','sub':ACT[n],'sid':SID[n],'institution':I,'iat':now,'exp':now+120,'role':'authenticated','anonymous':False};c.update(over)
 t=json.dumps(c,separators=(',',':'),sort_keys=True);return t,hmac.new(SECRET,t.encode(),hashlib.sha256).hexdigest()
def sql(n,action,p,expected=None,key=None,i=I,s=S,auth=None):
 t,m=auth or sign(n);return 'select fs09_api.execute('+','.join([lit(t),lit(m),lit(i),lit(s),lit(key or str(uuid.uuid4())),str(rev(i) if expected is None else expected),lit(action),lit(json.dumps(p))+'::jsonb'])+')'
def act(n,action,p,ok=True,reason=None,**kw):
 before=rev(kw.get('i',I));v=call(sql(n,action,p,**kw),CLIENT,ok,reason)
 if not ok: eq(rev(kw.get('i',I)),before)
 return json.loads(v) if ok else v
def report(n='observer',s=S,i=I,auth=None,ok=True,reason=None):
 t,m=auth or sign(n);v=call('select fs09_api.report('+','.join(map(lit,[t,m,i,s]))+')',CLIENT,ok,reason);return json.loads(v) if ok else v
def fixture():
 call('set search_path=fs09_private,pg_catalog; insert into fixture_key values(true,decode('+lit(SECRET.hex())+",'hex')); insert into institution(id) values("+lit(I)+'),('+lit(J)+'); insert into scope(i,s) values('+lit(I)+','+lit(S)+'),('+lit(I)+','+lit(T)+'),('+lit(J)+','+lit(U)+'); insert into principal(id) values '+','.join('('+lit(a)+')' for a in ACT.values())+'; insert into session(i,id,actor,expires) values '+','.join('('+','.join(map(lit,[I,SID[n],a]))+",clock_timestamp()+interval '1 hour')" for n,a in ACT.items())+';')
 caps={'maker':['stage','record','cancel','correct'],'verifier':['verify','review'],'reviewer':['review'],'reviewer2':['review'],'issuer':['review'],'manager':['revoke','close','custody'],'limited':['revoke'],'observer':['report'],'other':['report'],'expiring':['stage'],'revoked':['stage'],'anonymous':['stage']}
 rows=[]
 for n,cs in caps.items():
  for c in cs: rows.append('('+','.join(map(lit,[I,T if n=='other' else S,ACT[n],c]))+",clock_timestamp()+interval '1 hour',false)")
 for c in ('revoke','close','custody'):rows.append('('+','.join(map(lit,[I,T,ACT['manager'],c]))+",clock_timestamp()+interval '1 hour',false)")
 call('insert into fs09_private.grant_row values '+','.join(rows))
 call('insert into fs09_private.appointment values '+','.join('('+','.join(map(lit,[I,S,ACT['issuer'],k,before(7),str(datetime.date.fromisoformat(day())+datetime.timedelta(days=7))]))+',false)' for k in ('ack','validate','authorize','release','direct_pay','close_request')))
fixture()
def stage(label,kind='authorize',target=None,amount='10000',issuer='issuer',ref=None,n='maker',issued=None,content=None):
 target=target or uid('target-'+label);raw=content or ('synthetic evidence '+label).encode();p={'id':uid('evidence-'+label),'kind':kind,'target':target,'amount':amount,'issuer':ACT[issuer],'issued':issued or day(),'ref':ref or 'fixture-'+label,'content_hex':raw.hex()};act(n,'stage',p);return p,hashlib.sha256(raw).hexdigest()
def verify_payload(p,d):return {**{k:p[k] for k in ('id','kind','target','amount','issuer','issued','ref')},'digest':d}
def verified(label,**kw):
 p,d=stage(label,**kw);act('verifier','verify',verify_payload(p,d));return p,d
def record_payload(label,p,replaces=None):return {'id':uid('doc-'+label),'evidence':p['id'],**{k:p[k] for k in ('kind','target','amount','issuer','issued')},'replaces':replaces}
def document(label,**kw):
 p,d=verified(label,**kw);q=record_payload(label,p);act('maker','record',q);return q
def decide(d,status='accepted',n='reviewer',ok=True,reason=None,**kw):return act(n,'decide',{'id':d['id'],'status':status,'reason':'synthetic disposition'},ok,reason,**kw)
check('signed scoped report succeeds',lambda:eq(report()['documents'],[]))
check('wrong scope denied',lambda:report(s=T,ok=False,reason='scope or capability denied'))
check('other institution denied',lambda:report(i=J,ok=False,reason='invalid audience or identity'))
check('wrong capability denied',lambda:act('observer','hold',{'held':True},False,'scope or capability denied'))
check('forged signature denied',lambda:report(auth=(sign('observer')[0],'0'*64),ok=False,reason='invalid signature'))
check('wrong issuer denied',lambda:report(auth=sign('observer',iss='urn:wrong'),ok=False,reason='invalid audience or identity'))
check('wrong audience denied',lambda:report(auth=sign('observer',aud='wrong'),ok=False,reason='invalid audience or identity'))
check('anonymous signed session denied',lambda:report(auth=sign('observer',anonymous=True),ok=False,reason='invalid audience or identity'))
check('anon role denied',lambda:report(auth=sign('observer',role='anon'),ok=False,reason='invalid audience or identity'))
check('extra JWT-like claim denied',lambda:report(auth=sign('observer',user_metadata={'role':'admin'}),ok=False,reason='invalid claims'))
check('expired signed assertion denied',lambda:report(auth=sign('observer',iat=int(time.time())-20,exp=int(time.time())-1),ok=False,reason='expired or invalid assertion lifetime'))
check('overlong assertion denied',lambda:report(auth=sign('observer',exp=int(time.time())+900),ok=False,reason='expired or invalid assertion lifetime'))
check('future issued assertion denied',lambda:report(auth=sign('observer',iat=int(time.time())+5),ok=False,reason='expired or invalid assertion lifetime'))
check('session subject mismatch denied',lambda:report(auth=sign('observer',sid=SID['maker']),ok=False,reason='inactive session'))
check('unknown session denied',lambda:report(auth=sign('observer',sid=uid('bogus')),ok=False,reason='inactive session'))
check('untrusted database caller cannot execute',lambda:call(sql('manager','hold',{'held':True}),'fs09_outsider',False,'permission denied'))
check('gateway cannot read private evidence',lambda:call('select * from fs09_private.evidence',CLIENT,False,'permission denied'))
check('gateway cannot call privileged helper',lambda:call("select fs09_private.must(true,'x')",CLIENT,False,'permission denied'))
check('gateway cannot assume owner',lambda:call('set role fs09_owner',CLIENT,False,'permission denied'))
check('all private tables forced RLS',lambda:eq(call("select count(*) from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='fs09_private' and c.relkind='r' and not(c.relrowsecurity and c.relforcerowsecurity)"),'0'))
def rls():
 # Fault injection: even accidental SELECT grants do not reveal rows without policy.
 call('grant usage on schema fs09_private to fs09_gateway; grant select on fs09_private.principal to fs09_gateway')
 try: eq(call('select count(*) from fs09_private.principal',CLIENT),'0')
 finally:call('revoke select on fs09_private.principal from fs09_gateway; revoke usage on schema fs09_private from fs09_gateway')
check('forced RLS denies accidental raw SELECT grant',rls)
check('unknown action rejected',lambda:act('maker','mystery',{},False,'unknown action'))
check('extra property rejected',lambda:act('manager','hold',{'held':True,'actor':ACT['manager']},False,'invalid command shape'))
check('wrong boolean type rejected',lambda:act('manager','hold',{'held':'true'},False,'boolean required'))
p,d=stage('one');
check('exact byte hash persisted',lambda:eq(call('select encode(digest,\'hex\') from fs09_private.evidence where id='+lit(p['id'])),d),'evidence')
check('raw bytes excluded from command log',lambda:eq(call("select count(*) from fs09_private.command_log where payload ? 'content_hex'"),'0'),'evidence')
check('nonverified evidence cannot record',lambda:act('maker','record',record_payload('one',p),False,'query returned no rows'),'evidence')
check('bad digest denied',lambda:act('verifier','verify',verify_payload(p,'0'*64),False,'independent exact evidence verification required'),'evidence')
check('verify evidence independently',lambda:act('verifier','verify',verify_payload(p,d)),'evidence')
check('same verified evidence cannot verify again',lambda:act('verifier','verify',verify_payload(p,d),False,'duplicate key'),'evidence')
q=record_payload('one',p)
check('amount substitution denied',lambda:act('maker','record',{**q,'amount':'9999'},False,'evidence binding mismatch'),'evidence')
check('target substitution denied',lambda:act('maker','record',{**q,'target':uid('unrelated')},False,'evidence binding mismatch'),'evidence')
check('kind substitution denied',lambda:act('maker','record',{**q,'kind':'release'},False,'evidence binding mismatch'),'evidence')
check('noncanonical centavos denied',lambda:act('maker','record',{**q,'amount':'010000'},False,'canonical amount required'),'evidence')
check('numeric amount denied',lambda:act('maker','record',{**q,'amount':10000},False,'string required'),'evidence')
check('record verified document',lambda:act('maker','record',q),'evidence')
check('evidence reuse denied',lambda:act('maker','record',{**q,'id':uid('duplicate-doc')},False,'duplicate key'),'evidence')
check('issuer may not review',lambda:decide(q,n='issuer',ok=False,reason='independent document decision required'),'lifecycle')
check('evidence verifier may not decide',lambda:decide(q,n='verifier',ok=False,reason='independent document decision required'),'lifecycle')
check('independent acceptance',lambda:decide(q),'lifecycle')
check('accepted cannot cancel',lambda:act('maker','cancel',{'id':q['id'],'reason':'invalid cancellation'},False,'duplicate key'),'lifecycle')
check('accepted cannot be decided again',lambda:decide(q,n='reviewer2',ok=False,reason='duplicate key'),'lifecycle')
check('scope-limited read omits other scopes',lambda:eq(report('other',T)['documents'],[]),'security')
check('report omits raw bytes and Curia-held balance',lambda: (eq(report()['curia_balance'],None),eq(set(report()['documents'][0]),{'id','kind','target','amount','status'})),'security')
check('accepted history immutable even owner-role update',lambda:call('set role fs09_owner; update fs09_private.document set amount=1 where id='+lit(q['id']),ok=False,reason='append-only history'),'lifecycle')
rej=document('rejected');check('reject pending document',lambda:decide(rej,'rejected'),'lifecycle')
rp,_=verified('replacement',target=rej['target']);replacement=record_payload('replacement',rp,rej['id']);check('replacement after rejection',lambda:act('maker','record',replacement),'lifecycle');decide(replacement)
can=document('cancelled');check('cancel pending by recorder',lambda:act('maker','cancel',{'id':can['id'],'reason':'withdrawn'}),'lifecycle')
bad,_=verified('invalid-replace',target=q['target']);check('accepted document cannot be replaced',lambda:act('maker','record',record_payload('invalid-replace',bad,q['id']),False,'replacement requires'),'lifecycle')
corr={'id':uid('correction-one'),'document':q['id'],'reason':'review discrepancy only'};check('accepted document correction docket',lambda:act('maker','correct',corr),'lifecycle')
check('prior decision reviewer cannot approve correction',lambda:act('reviewer','review_correction',{'id':corr['id'],'approved':True,'reason':'no'},False,'independent correction review required'),'lifecycle')
check('independent correction review without financial posting',lambda:eq(act('reviewer2','review_correction',{'id':corr['id'],'approved':True,'reason':'proposal only'})['financial_write'],False),'lifecycle')
check('original amount unchanged after correction review',lambda:eq(call('select amount from fs09_private.document where id='+lit(q['id'])),'10000'),'lifecycle')
# Issuer kind, current authority, and canonical identity.
np,_=verified('unappointed-kind',kind='liquidate');check('issuer not appointed for document kind',lambda:act('maker','record',record_payload('unappointed-kind',np),False,'issuer authority denied'),'evidence')
expdoc=document('expired-authority',kind='release');call("update fs09_private.appointment set revoked=true where i="+lit(I)+" and s="+lit(S)+" and kind='release'")
check('authority rechecked at acceptance',lambda:decide(expdoc,ok=False,reason='issuer authority denied'),'evidence');decide(expdoc,'rejected');call("update fs09_private.appointment set revoked=false where kind='release'")
# Exact replay without repeated effects; revoked session/grant replay denied in races below.
key=uid('replay');data={'held':False};result=act('manager','hold',data,key=key);check('exact replay unchanged revision',lambda:eq(act('manager','hold',data,key=key,expected=0),result),'concurrency')
check('changed replay rejected',lambda:act('manager','hold',{'held':True},key=key,expected=0,ok=False,reason='replay conflict'),'concurrency')
check('stale revision rejected',lambda:act('manager','hold',{'held':False},expected=0,ok=False,reason='stale revision'),'concurrency')
# Actual contention: first command holds the institution row lock through a real transaction;
# second is observed waiting via pg_stat_activity before the first transaction commits.
def wait_for(app,event,timeout=5):
 end=time.monotonic()+timeout
 while time.monotonic()<end:
  if call('select count(*) from pg_stat_activity where application_name='+lit(app)+' and '+event)!='0':return
  time.sleep(.02)
 raise AssertionError('did not observe '+app+' '+event)
def contest(first,second,second_reason,seconds=1.2):
 global C
 C+=1;app1='fs09-first-'+str(C);app2='fs09-second-'+str(C);p1=p2=None
 try:
  p1=subprocess.Popen(P+['-U',CLIENT,'-c','begin; '+first+'; select pg_sleep('+str(seconds)+'); commit'],stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=True,env={**os.environ,'PGAPPNAME':app1})
  wait_for(app1,"wait_event='PgSleep'")
  p2=subprocess.Popen(P+['-U',CLIENT,'-c',second],stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=True,env={**os.environ,'PGAPPNAME':app2})
  wait_for(app2,"wait_event_type='Lock'")
  a,b=p1.communicate(timeout=10);c,d=p2.communicate(timeout=10)
  assert p1.returncode==0 and p2.returncode!=0 and second_reason in d,(a,b,c,d)
 finally:
  for pp in (p1,p2):
   if pp is not None and pp.poll() is None:pp.kill();pp.communicate()

def hold_race():
 d=document('hold-race',kind='validate');r=rev();contest(sql('manager','hold',{'held':True},expected=r),sql('reviewer','decide',{'id':d['id'],'status':'accepted','reason':'race'},expected=r+1),'custody hold');eq(rev(),r+1);act('manager','hold',{'held':False});decide(d)
check('real custody hold versus validation contention',hold_race,'concurrency')
def revocation_race():
 # Valid scoped stage capability before lock; session revoked while second waits.
 n='revoked';p={'id':uid('revoked-ev'),'kind':'authorize','target':uid('revoked-target'),'amount':'1','issuer':ACT['issuer'],'issued':day(),'ref':'revoked-proof','content_hex':'abcd'};r=rev();contest(sql('manager','revoke_session',{'session':SID[n]},expected=r),sql(n,'stage',p,expected=r+1),'inactive session');eq(rev(),r+1)
check('real session revocation versus command contention',revocation_race,'concurrency')
def grant_race():
 n='expiring';p={'id':uid('grant-ev'),'kind':'authorize','target':uid('grant-target'),'amount':'1','issuer':ACT['issuer'],'issued':day(),'ref':'grant-proof','content_hex':'abcd'};r=rev();contest(sql('manager','revoke_grant',{'actor':ACT[n],'capability':'stage'},expected=r),sql(n,'stage',p,expected=r+1),'scope or capability denied');eq(rev(),r+1)
check('real grant revocation versus command contention',grant_race,'concurrency')
def expiry_race():
 r=rev();now=int(time.time());auth=sign('reviewer',iat=now,exp=now+2);d=document('expiry-race');r=rev();now=int(time.time());auth=sign('reviewer',iat=now,exp=now+2);contest(sql('manager','hold',{'held':False},expected=r),sql('reviewer','decide',{'id':d['id'],'status':'accepted','reason':'expired'},expected=r+1,auth=auth),'expired assertion',seconds=2.8);eq(rev(),r+1);decide(d)
check('assertion expiry during actual lock wait',expiry_race,'concurrency')
def closure_race():
 p,_=verified('close-race');q=record_payload('close-race',p);r=rev();contest(sql('maker','record',q,expected=r),sql('manager','close',{'through':before()},expected=r+1),'unresolved documentary work');eq(rev(),r+1);decide(q,'rejected');act('manager','close',{'through':before()})
check('real pending documentary work versus period close',closure_race,'concurrency')
check('same-day closing rejected',lambda:act('manager','close',{'through':day()},False,'invalid close date'),'concurrency')
check('Manila midnight boundary deterministic calculation',lambda:eq(call("select fs09_private.manila_day('2026-12-31 15:59:59+00')::text||'|'||fs09_private.manila_day('2026-12-31 16:00:00+00')::text"),'2026-12-31|2027-01-01'),'concurrency')
# Additional assurance challenge: evidence metadata, auth lifetime and replay.
p2,d2=stage('assurance-metadata')
check('digest-only attestation rejected',lambda:act('verifier','verify',{'id':p2['id'],'digest':d2},False,'invalid command shape'),'evidence')
check('verifier cannot attest substituted amount',lambda:act('verifier','verify',{**verify_payload(p2,d2),'amount':'1'},False,'independent exact evidence verification required'),'evidence')
check('verifier cannot attest substituted issuer',lambda:act('verifier','verify',{**verify_payload(p2,d2),'issuer':ACT['reviewer']},False,'independent exact evidence verification required'),'evidence')
check('verifier cannot attest substituted reference',lambda:act('verifier','verify',{**verify_payload(p2,d2),'ref':'wrong'},False,'independent exact evidence verification required'),'evidence')
# Temporary fixture-only grants to challenge independence even with multiple capabilities.
call('insert into fs09_private.grant_row values ('+','.join(map(lit,[I,S,ACT['maker'],'verify']))+",clock_timestamp()+interval '1 hour',false), ("+','.join(map(lit,[I,S,ACT['issuer'],'verify']))+",clock_timestamp()+interval '1 hour',false)")
check('evidence uploader cannot self-verify',lambda:act('maker','verify',verify_payload(p2,d2),False,'independent exact evidence verification required'),'evidence')
check('named issuer cannot serve as evidence verifier',lambda:act('issuer','verify',verify_payload(p2,d2),False,'independent exact evidence verification required'),'evidence')
act('verifier','verify',verify_payload(p2,d2));check('verified binding digest persists',lambda:eq(call('select octet_length(binding_digest) from fs09_private.verification where id='+lit(p2['id'])),'32'),'evidence')
# Scope and institutional isolation of evidence uniqueness.
pdup={**p2,'id':uid('dup-byte'),'ref':'different-ref'}
check('same bytes under new reference denied',lambda:act('maker','stage',pdup,False,'duplicate key'),'evidence')
pdup={**p2,'id':uid('dup-ref'),'content_hex':'abcd','ref':p2['ref']}
check('same reference under new bytes denied',lambda:act('maker','stage',pdup,False,'duplicate key'),'evidence')
# Signed malformed claims must fail, even with the fixture signing authority.
raw,_=sign('observer');raw=raw[:-1]+',"role":"authenticated"}';mac=hmac.new(SECRET,raw.encode(),hashlib.sha256).hexdigest()
check('duplicate signed claim rejected',lambda:report(auth=(raw,mac),ok=False,reason='invalid claims'))
check('noncanonical subject rejected',lambda:report(auth=sign('observer',sub=ACT['observer'].upper()),ok=False,reason='invalid subject'))
call('update fs09_private.principal set active=false where id='+lit(ACT['observer']))
check('disabled principal denied',lambda:report(ok=False,reason='inactive session'));call('update fs09_private.principal set active=true where id='+lit(ACT['observer']))
call("update fs09_private.session set expires=clock_timestamp()-interval '1 second' where id="+lit(SID['observer']))
check('expired live session denied',lambda:report(ok=False,reason='inactive session'));call("update fs09_private.session set expires=clock_timestamp()+interval '1 hour' where id="+lit(SID['observer']))
call("update fs09_private.grant_row set expires=clock_timestamp()-interval '1 second' where actor="+lit(ACT['observer']))
check('expired report grant denied',lambda:report(ok=False,reason='scope or capability denied'));call("update fs09_private.grant_row set expires=clock_timestamp()+interval '1 hour' where actor="+lit(ACT['observer']))
# Scope containment of session administration and replay reauthorization.
check('limited scope cannot revoke unrelated session',lambda:act('limited','revoke_session',{'session':SID['other']},False,'session revocation denied'),'security')
key=uid('revoked-replay');p={'id':uid('replay-ev'),'kind':'authorize','target':uid('replay-target'),'amount':'1','issuer':ACT['issuer'],'issued':day(),'ref':'replay-proof','content_hex':'a1b2'};act('maker','stage',p,key=key);act('manager','revoke_grant',{'actor':ACT['maker'],'capability':'stage'});check('revoked capability rejects exact replay',lambda:act('maker','stage',p,key=key,expected=0,ok=False,reason='scope or capability denied'),'security')
check('institution revision matches immutable command count',lambda:eq(call('select revision=(select count(*) from fs09_private.command_log where i='+lit(I)+') from fs09_private.institution where id='+lit(I)),'t'),'lifecycle')
print('FS09 GROUPS '+json.dumps(counts,sort_keys=True),flush=True);print('FS09 TOTAL NAMED CASES PASSED '+str(N),flush=True);print('ACTUAL LOCK CONTENTION SCENARIOS '+str(C),flush=True)
