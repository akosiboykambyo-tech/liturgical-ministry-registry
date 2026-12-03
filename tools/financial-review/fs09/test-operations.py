"""Run only in the disposable FS09 bridge harness; reuse the pinned synthetic fixture setup."""
from pathlib import Path
src=Path('test-bridge.py').read_text()
marker='def bridge_sql('
assert src.count(marker)==1
prefix=src.split(marker)[0]
seed_marker='# Install the bridge only after trusted synthetic setup'
assert prefix.count(seed_marker)==1
before,after=prefix.split(seed_marker)
exec(compile(before,'inherited-fixture-prefix','exec'))
# Seed a trusted release to exercise the authenticated expense/return controls.
release_id=uid('operation-release')
la('maker','document',release_id,kind='release',target=rq,amount='10000',issuer='curia-fixture',issued=day())
la('custodian','attest',release_id)
la('reviewer','review_document',release_id)
exec(compile(seed_marker+after,'inherited-bridge-install','exec'))
# The prefix creates the original direct-pay fixtures, not a replacement test.
ACT['custodian']=uid('custodian');SID['custodian']=uid('session:custodian')
query('insert into fs09_private.principal(id) values('+lit(ACT['custodian'])+'); insert into fs09_private.session(i,id,actor,expires) values('+','.join(map(lit,[I,SID['custodian'],ACT['custodian']]))+",clock_timestamp()+interval '1 hour'); insert into fs09_private.ledger_actor_map values("+','.join(map(lit,[I,ACT['custodian'],'custodian']))+')')
query('insert into fs09_private.grant_row values '+','.join('('+','.join(map(lit,[I,S,ACT[n],'stage']))+",clock_timestamp()+interval '1 hour',false)" for n in ['verifier','reviewer','reviewer2','custodian']))
query('insert into fs09_private.grant_row values('+','.join(map(lit,[I,S,ACT['reviewer2'],'verify']))+",clock_timestamp()+interval '1 hour',false)")
subprocess.run(P+['-U',ADMIN,'-f','operations.REVIEW-ONLY.sql'],check=True,stdout=subprocess.DEVNULL)
actions={'maker':['obligation','claim','batch','submit','handover','respond','budget','request'],'verifier':['collection','booklet','flag','review_count','resolve_count','approve_calibration','retire_calibration','recover_print','approve_budget','endorse'],'custodian':['ack_stock','count','calibration','reserve','receipt','print_intent','print','expense','return'],'reviewer':['discrepancy'],'observer':['report']}
query('insert into fs09_private.operation_grant values '+','.join('('+','.join(map(lit,[I,S,ACT[n],a]))+",clock_timestamp()+interval '1 hour',false)" for n,cs in actions.items() for a in cs))
def verify(n,a,p,proof=None,verifier=None,ref=None,raw=None,ok=True,reason=None):
 id=proof or str(uuid.uuid4());v=verifier or ('reviewer2' if n=='verifier' else 'verifier');t,m=auth(v)
 args=[t,m,I,S,id,ACT[n],a]
 sql='select fs09_api.verify_operation('+','.join(map(lit,args))+','+lit(json.dumps(p))+'::jsonb,'+lit(ref or id)+','+lit((raw or ('synthetic evidence '+id).encode()).hex())+')'
 query(sql,CLIENT,ok,reason);return id
def opsql(n,a,p,proof,request=None,expected=None,token=None,scope=S):
 t,m=token or auth(n);args=[t,m,I,scope,request or str(uuid.uuid4())]
 return 'select fs09_api.apply_operation('+','.join(map(lit,args))+','+str(ledger_rev() if expected is None else expected)+','+lit(a)+','+lit(json.dumps(p))+'::jsonb,'+lit(proof)+')'
def op(n,a,p,proof=None,ok=True,reason=None,**kw):
 proof=proof or verify(n,a,p);before=revisions()
 out=query(opsql(n,a,p,proof,**kw),CLIENT,ok,reason)
 if not ok:eq(revisions(),before)
 return json.loads(out) if ok else out
def go(n,a,**p):return op(n,a,p)
def report(n='observer',ok=True,reason=None):
 t,m=auth(n);o=query('select fs09_api.operational_report('+','.join(map(lit,[t,m,I,S]))+')',CLIENT,ok,reason);return json.loads(o) if ok else o
def packet(batch):return query("select packet_digest from finance_v2_review.remittance where id="+lit(batch))
def count_applied(proof):return query('select count(*) from fs09_private.operation_apply where proof='+lit(proof))
p={'id':'c-ob','source':'c-source','quantity':'1','rate':'10000'}
proof_id=verify('maker','obligation',p)
check('forged operational assertion denied',lambda:op('maker','obligation',p,proof_id,False,'invalid signature',token=(auth('maker')[0],'0'*64)))
check('exact evidence payload binding',lambda:op('maker','obligation',{**p,'rate':'10001'},proof_id,False,'operational evidence binding mismatch'))
check('unknown scope denied',lambda:op('maker','obligation',p,proof_id,False,scope=T))
check('self verification denied',lambda:verify('verifier','booklet',{'id':'x','series':'X','first':'000001','last':'000002','custodian':'custodian'},verifier='verifier',ok=False,reason='independent verifier'))
check('documentary command not on operational allowlist',lambda:verify('maker','document',{'id':'x'},ok=False,reason='invalid operational proof'))
check('period close not on operational allowlist',lambda:verify('maker','close',{'id':'x'},ok=False,reason='invalid operational proof'))
key=str(uuid.uuid4());res=op('maker','obligation',p,proof_id,request=key)
check('authenticated obligation committed',lambda:eq(query("select amount from finance_v2_review.obligation where id='c-ob'"),'10000'))
check('exact replay uses original ledger revision',lambda:eq(op('maker','obligation',p,proof_id,request=key,expected=0),res))
check('proof cannot be consumed twice',lambda:op('maker','obligation',p,proof_id,False,'operational proof consumed'))
check('authenticated claim',lambda:go('maker','claim',id='c-cl',obligation='c-ob',amount='10000'))
check('authenticated collection',lambda:go('verifier','collection',id='c-col',claim='c-cl'))
check('authenticated booklet registration',lambda:go('verifier','booklet',id='c-book',series='ORC',first='000001',last='000002',custodian='custodian'))
check('authenticated custody acknowledgment',lambda:go('custodian','ack_stock',id='c-book'))
fields=['date','receivedFrom','amountInWords','amountInline','description','lineAmount','total','cashMark','cashAmount','checkMark','checkNumber','bank','checkAmount','receivedBy']
layout={'dx':0,'dy':0,'fields':[{'id':v,'x':300,'y':300+i*1000,'width':5000,'height':500} for i,v in enumerate(fields)]}
check('authenticated calibration',lambda:go('custodian','calibration',id='c-cal',device='review-printer',layout=layout))
digest=query("select digest from finance_v2_review.calibration where id='c-cal'")
check('independent calibration approval',lambda:go('verifier','approve_calibration',id='c-cal',digest=digest,device='review-printer',detached=True,original_legible=True,duplicate_legible=True,actual_scale=True))
check('receipt reservation',lambda:go('custodian','reserve',id='c-res',series='ORC',serial='000001',collection='c-col'))
check('receipt issuance',lambda:go('custodian','receipt',id='c-r',series='ORC',serial='000001',collection='c-col',calibration='c-cal'))
check('receipt print intent',lambda:go('custodian','print_intent',id='c-r',device='review-printer',intent='c-int'))
check('receipt confirmed',lambda:go('custodian','print',id='c-r',intent='c-int',outcome='confirmed',original=True,duplicate=True))
check('remittance batch',lambda:go('maker','batch',id='c-batch',receipts=['c-r']))
check('remittance submission',lambda:go('maker','submit',id='c-batch',packet=packet('c-batch')))
check('remittance handover',lambda:go('maker','handover',id='c-batch',packet=packet('c-batch')))
check('budget draft',lambda:go('maker','budget',id='c-bud',amount='50000',year=day()[:4]))
check('budget approval',lambda:go('verifier','approve_budget',id='c-bud'))
check('requisition',lambda:go('maker','request',id='c-rq',budget='c-bud',amount='50000'))
check('requisition endorsement',lambda:go('verifier','endorse',id='c-rq'))
def bad_rollback():
 pp={'id':'c-duplicate','claim':'c-cl'};e=verify('verifier','collection',pp);r=revisions();op('verifier','collection',pp,e,False,'duplicate key');eq(revisions(),r);eq(count_applied(e),'0')
 eq(query("select count(*) from finance_v2_review.evidence where ref="+lit(e)),'0')
check('failed financial command rolls back proof consumption and ledger',bad_rollback)
def revoke_replay():
 query("update fs09_private.operation_grant set revoked=true where actor="+lit(ACT['maker'])+" and action='obligation'")
 op('maker','obligation',p,proof_id,False,'action grant denied',request=key)
 query("update fs09_private.operation_grant set revoked=false where actor="+lit(ACT['maker'])+" and action='obligation'")
check('revoked action rejects exact replay',revoke_replay)
def revoke_verifier():
 pp={'id':'c-v-rev','source':'c-v-rev','quantity':'1','rate':'1'};e=verify('maker','obligation',pp)
 query("update fs09_private.session set revoked=true where id="+lit(SID['verifier']))
 op('maker','obligation',pp,e,False,'verifier authority inactive')
 query("update fs09_private.session set revoked=false where id="+lit(SID['verifier']))
check('revoked evidence verifier denies application',revoke_verifier)
def custody_hold():
 pp={'id':'c-held','source':'c-held','quantity':'1','rate':'1'};e=verify('maker','obligation',pp)
 query("update fs09_private.scope set held=true where i="+lit(I)+" and s="+lit(S))
 op('maker','obligation',pp,e,False,'scope custody hold')
 query("update fs09_private.scope set held=false where i="+lit(I)+" and s="+lit(S))
check('scope hold blocks operation',custody_hold)
def race_ops():
 ps=[{'id':'c-race-a','source':'c-race-a','quantity':'1','rate':'1'},{'id':'c-race-b','source':'c-race-b','quantity':'1','rate':'1'}]
 es=[verify('maker','obligation',p) for p in ps];r=ledger_rev();ss=[opsql('maker','obligation',p,e,expected=r) for p,e in zip(ps,es)]
 def run(sql):return subprocess.run(P+['-U',CLIENT,'-c','begin; '+sql+'; select pg_sleep(0.2); commit'],capture_output=True,text=True,timeout=10)
 with concurrent.futures.ThreadPoolExecutor(2) as pool:rs=list(pool.map(run,ss))
 eq(sorted(x.returncode for x in rs),[0,1]);assert 'stale ledger revision' in next(x.stderr for x in rs if x.returncode);eq(ledger_rev(),r+2)
check('concurrent operations share ledger revision',race_ops)
check('observer report contains real synthetic balances',lambda:eq(report()['report']['collected'],'10000'))
check('unauthorized report denied',lambda:report('maker',False,'ledger capability denied'))
check('private operation proof unavailable',lambda:query('select * from fs09_private.operation_proof',CLIENT,False,'permission denied'))
check('private ledger worker unavailable',lambda:query("select finance_v2_review.fs09c_apply('fixture','parish','maker',gen_random_uuid(),0,'obligation','{}','x','x')",CLIENT,False,'permission denied'))
check('ledger reconciliation after signed operations',lambda:eq(query("select finance_v2_review.reconcile('fixture')"),'t'))
check('operational proof and apply records forced RLS',lambda:eq(query("select count(*) from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='fs09_private' and c.relname in ('operation_proof','operation_apply','operation_grant') and c.relrowsecurity and c.relforcerowsecurity"),'3'))
check('authenticated expense',lambda:go('custodian','expense',id='c-expense',release=release_id,amount='6000'))
check('authenticated fund return',lambda:go('custodian','return',id='c-return',release=release_id,amount='4000'))
check('release cannot be overspent after full disposition',lambda:op('custodian','expense',{'id':'c-overspend','release':release_id,'amount':'1'},ok=False,reason='release balance'))
check('cash expense reflected in actual expenditure',lambda:eq(report()['report']['actual'],'6000'))
check('unknown command field cannot be verified',lambda:verify('maker','obligation',{**p,'fake':'x'},ok=False,reason='unknown command property'))
def duplicate_evidence():
 pp={'id':'c-dup-proof','source':'c-dup-proof','quantity':'1','rate':'1'}
 verify('maker','obligation',pp,ref='duplicate-proof-reference',raw=b'exact synthetic bytes')
 verify('maker','obligation',pp,ref='duplicate-proof-reference',raw=b'different bytes',ok=False,reason='duplicate key')
 verify('maker','obligation',pp,ref='different-reference',raw=b'exact synthetic bytes',ok=False,reason='duplicate key')
check('evidence reference and content digest globally unique',duplicate_evidence)
def tamper_link():
 # Privileged fault injection, rollback; no ordinary-client mutation claim.
 sql="begin; alter table fs09_private.operation_apply disable trigger immutable_history; update fs09_private.operation_apply set revision=revision+1 where proof="+lit(proof_id)+"; select fs09_private.assert_operation_log("+lit(I)+","+lit(S)+"); rollback"
 query(sql,ADMIN,False,'operational ledger linkage mismatch')
check('reconciler detects privileged altered ledger linkage',tamper_link)
def blocked_operation(mode):
 pp={'id':'c-wait-'+mode,'source':'c-wait-'+mode,'quantity':'1','rate':'1'}; e=verify('maker','obligation',pp);before=revisions()
 if mode=='expiry':
  query("update finance_v2_review.capability set expires=clock_timestamp()+interval '2 seconds' where actor='maker' and cap='obligation'")
  update=""; err='ledger capability denied'
 else:
  update="; update fs09_private.operation_grant set revoked=true where i="+lit(I)+" and s="+lit(S)+" and actor="+lit(ACT['maker'])+" and action='obligation'"; err='action grant denied'
 admin=subprocess.Popen(P+['-U',ADMIN,'-c',"begin; select id from fs09_private.institution where id="+lit(I)+" for update; select pg_sleep(3)"+update+"; commit"],stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=True)
 end=time.monotonic()+4
 while time.monotonic()<end:
  if int(query("select count(*) from pg_stat_activity where pid<>pg_backend_pid() and wait_event='PgSleep' and query like '%select id from fs09_private.institution%'"))>0:break
  time.sleep(.05)
 else:raise AssertionError('administrator lock not observed')
 client=subprocess.Popen(P+['-U',CLIENT,'-c',opsql('maker','obligation',pp,e,expected=before[0])],stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=True)
 blocked=False;end=time.monotonic()+1.3
 while time.monotonic()<end:
  if int(query("select count(*) from pg_stat_activity where usename='fs09_fixture' and wait_event_type='Lock'"))>0:blocked=True;break
  time.sleep(.05)
 ao,ae=admin.communicate(timeout=10);co,ce=client.communicate(timeout=10)
 assert admin.returncode==0 and blocked and client.returncode!=0 and err in ce,(ao,ae,co,ce,blocked)
 eq(revisions(),before);eq(count_applied(e),'0')
 query("update finance_v2_review.capability set expires=clock_timestamp()+interval '1 hour' where actor='maker' and cap='obligation'")
 query("update fs09_private.operation_grant set revoked=false where actor="+lit(ACT['maker'])+" and action='obligation'")
check('action revocation during observed lock wait rejects operation',lambda:blocked_operation('revocation'))
check('legacy permission expiry during observed lock wait rejects operation',lambda:blocked_operation('expiry'))
print('FS09C NAMED CASES PASSED',N,flush=True)
print('FS09C FINAL REPORT',json.dumps(report(),sort_keys=True),flush=True)
