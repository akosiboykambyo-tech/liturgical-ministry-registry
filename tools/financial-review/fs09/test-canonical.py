"""Disposable integration only. Runs unchanged documentary suite before installing FS09D."""
from pathlib import Path
exec(compile(Path('test-documents.py').read_text(),'inherited-documentary-suite','exec'))
subprocess.run(P+['-U',ADMIN,'-f','canonical.REVIEW-ONLY.sql'],check=True,stdout=subprocess.DEVNULL)
N=0
def external():
 return int(query('select revision from fs09_private.unified_revision where i='+lit(I)))
def api_sql(n,channel,body,request=None,expected=None,token=None,scope=S):
 t,m=token or auth(n)
 return 'select fs09_api.command_v2('+','.join(map(lit,[t,m,I,scope,request or str(uuid.uuid4())]))+','+str(external() if expected is None else expected)+','+lit(channel)+','+lit(json.dumps(body))+'::jsonb)'
def api(n,channel,body,ok=True,reason=None,**kw):
 before=(external(),revisions())
 out=query(api_sql(n,channel,body,**kw),CLIENT,ok,reason)
 if not ok:eq((external(),revisions()),before)
 return json.loads(out) if ok else out
def current_report(n='observer',ok=True,reason=None):
 t,m=auth(n)
 out=query('select fs09_api.report_v2('+','.join(map(lit,[t,m,I,S]))+')',CLIENT,ok,reason)
 return json.loads(out) if ok else out
def increment(n,channel,body,**kw):
 before=external();out=api(n,channel,body,**kw);eq(external(),before+1);eq(out['revision'],before+1);assert 'ledger_revision' not in out and 'review_revision' not in out;return out
def proof_body(label,p):
 return dict(action='obligation',id=uid('canonical-proof:'+label),actor=ACT['maker'],payload=p,ref='canonical:'+label,content_hex=('synthetic canonical '+label).encode().hex())
def apply_body(proof,p):
 return dict(action='obligation',payload=p,proof=proof['id'])
def dbody(action,p):
 return dict(action=action,payload=p,packet=None)
def sbody(action,p):
 return dict(action=action,payload=p)
def grant(n,cap):
 query('insert into fs09_private.grant_row(i,s,actor,cap,expires) values('+','.join(map(lit,[I,S,ACT[n],cap]))+",clock_timestamp()+interval '1 hour') on conflict(i,s,actor,cap) do update set revoked=false,expires=excluded.expires")
def assert_history():
 eq(query('select revision=(select count(*) from fs09_private.unified_event where i='+lit(I)+') and revision=(select coalesce(max(revision),0) from fs09_private.unified_event where i='+lit(I)+') from fs09_private.unified_revision where i='+lit(I)),'t')

check('canonical report exposes only one external revision',lambda:(eq(current_report()['revision'],0),eq(set(current_report()) & {'ledger_revision','review_revision'},set())))
check('old gateway entrypoints inaccessible',lambda:eq(query("select count(*) from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='fs09_api' and has_function_privilege('fs09_fixture',p.oid,'EXECUTE') and p.proname not in ('command_v2','report_v2')"),'0'))
check('canonical event and projection raw reads denied',lambda:query('select * from fs09_private.unified_event',CLIENT,False,'permission denied'))
check('canonical helper execution denied',lambda:query('select fs09_private.unified_lock('+lit(I)+','+lit(S)+')',CLIENT,False,'permission denied'))
check('canonical tables forced RLS',lambda:eq(query("select count(*) from pg_class c join pg_namespace n on n.oid=c.relnamespace where n.nspname='fs09_private' and c.relname in ('unified_revision','unified_event') and c.relrowsecurity and c.relforcerowsecurity"),'2'))
p=dict(id='canonical-ob1',source='canonical-source1',quantity='1',rate='500')
b=proof_body('one',p);vk=uid('canonical-verify-one');ak=uid('canonical-apply-one')
check('canonical forged assertion rejected',lambda:api('verifier','verify_operation',b,False,'invalid signature',token=(auth('verifier')[0],'0'*64)))
check('canonical wrong scope rejected',lambda:api('verifier','verify_operation',b,False,'scope or capability denied',scope=T))
check('canonical stale verification denied',lambda:api('verifier','verify_operation',b,False,'stale unified revision',expected=1))
check('canonical verification increments revision',lambda:increment('verifier','verify_operation',b,request=vk))
def replay_proof():
 before=external();out=api('verifier','verify_operation',b,request=vk,expected=0);eq(out['revision'],before);eq(external(),before)
check('canonical proof replay does not increment revision',replay_proof)
check('canonical changed verification replay denied',lambda:api('verifier','verify_operation',b|{'ref':'different'},False,'unified replay conflict',request=vk,expected=0))
check('canonical stale financial apply denied after verification',lambda:api('maker','apply_operation',apply_body(b,p),False,'stale unified revision',request=ak,expected=0))
check('canonical financial apply increments same revision',lambda:increment('maker','apply_operation',apply_body(b,p),request=ak))
def replay_operation():
 before=(external(),revisions());out=api('maker','apply_operation',apply_body(b,p),request=ak,expected=0);eq(out['revision'],before[0]);eq((external(),revisions()),before)
check('canonical financial replay is idempotent',replay_operation)
check('canonical changed apply replay denied',lambda:api('maker','apply_operation',apply_body(b,p|{'rate':'501'}),False,'unified replay conflict',request=ak,expected=0))
# A duplicate financial object is denied without consuming the new proof or advancing revision.
dup=proof_body('duplicate',p);increment('verifier','verify_operation',dup)
check('canonical failed operation rolls back both revisions and proof consumption',lambda:(api('maker','apply_operation',apply_body(dup,p),False),eq(query("select count(*) from fs09_private.operation_apply where proof="+lit(dup['id'])),'0')))
raw=b'canonical synthetic documentary proof';meta=dict(kind='direct_pay',target=rq,amount='1',issuer=ACT['issuer'],issued=day(),ref='canonical:document')
e=uid('canonical-document-evidence');d=uid('canonical-document');stage=dict(meta,id=e,content_hex=raw.hex())
check('canonical cross-channel request conflict denied',lambda:api('maker','document',dbody('stage',stage),False,'unified replay conflict',request=ak))
check('canonical document stage increments same revision',lambda:increment('maker','document',dbody('stage',stage)))
check('canonical document verify increments same revision',lambda:increment('verifier','document',dbody('verify',dict(meta,id=e,digest=hashlib.sha256(raw).hexdigest()))))
record=dict(id=d,evidence=e,kind=meta['kind'],target=meta['target'],amount=meta['amount'],issuer=meta['issuer'],issued=meta['issued'],replaces=None)
check('canonical document recording increments same revision',lambda:increment('maker','document',dbody('record',record)))
check('canonical documentary cancellation increments same revision',lambda:(increment('maker','document',dbody('cancel',dict(id=d,reason='synthetic cancellation'))),eq(pair(d),'cancelled|cancelled')))
# Administrative actions run through the same canonical boundary.
grant('custodian','custody');grant('reviewer2','revoke');grant('maker','correct')
p2=dict(id='canonical-ob2',source='canonical-source2',quantity='1',rate='600');b2=proof_body('two',p2);increment('verifier','verify_operation',b2)
check('canonical signed scope hold increments shared revision',lambda:increment('custodian','security',sbody('hold',{'held':True})))
check('canonical hold blocks financial mutation',lambda:api('maker','apply_operation',apply_body(b2,p2),False,'scope custody hold'))
check('canonical signed hold release increments shared revision',lambda:increment('custodian','security',sbody('hold',{'held':False})))
check('canonical authorized retry after hold release succeeds',lambda:increment('maker','apply_operation',apply_body(b2,p2)))
accepted=query("select doc from fs09_private.disposition where status='accepted' and actor="+lit(ACT['reviewer'])+" order by doc limit 1")
cor=uid('canonical-correction')
before_money=current_report()['report']
check('canonical nonmonetary correction docket advances revision',lambda:increment('maker','security',sbody('correct',dict(id=cor,document=accepted,reason='synthetic correction docket'))))
check('canonical correction requester cannot review own docket',lambda:api('maker','security',sbody('review_correction',dict(id=cor,approved=True,reason='invalid self-review')),False))
check('canonical independent correction review does not post money',lambda:(increment('reviewer2','security',sbody('review_correction',dict(id=cor,approved=True,reason='synthetic independent review'))),eq(current_report()['report'],before_money)))
# Fail closed: no control-only period seal can masquerade as an authoritative close.
check('canonical incomplete period seal not exposed',lambda:api('reviewer2','security',sbody('close',dict(through=day())),False,'unsupported security command'))
# Actual competing connections use a single external revision.
pa=dict(id='canonical-race-a',source='canonical-race-source-a',quantity='1',rate='700')
pb=dict(id='canonical-race-b',source='canonical-race-source-b',quantity='1',rate='800')
ba=proof_body('race-a',pa);bb=proof_body('race-b',pb);increment('verifier','verify_operation',ba);increment('verifier','verify_operation',bb)
def race():
 before=external()
 sqls=[api_sql('maker','apply_operation',apply_body(x,y),expected=before) for x,y in ((ba,pa),(bb,pb))]
 with concurrent.futures.ThreadPoolExecutor(max_workers=2) as pool:
  rr=list(pool.map(lambda sql:subprocess.run(P+['-U',CLIENT,'-c',sql],capture_output=True,text=True,timeout=20),sqls))
 eq(sorted(x.returncode==0 for x in rr),[False,True]);assert 'stale unified revision' in next(x.stderr for x in rr if x.returncode)
 eq(external(),before+1)
check('canonical competing connections share one revision',race)
# Action-specific signed revocation is separately scoped and attributable.
revop=sbody('revoke_operation_grant',dict(actor=ACT['maker'],selector={'action':'obligation'},reason='synthetic action revocation'))
revdoc=sbody('revoke_document_grant',dict(actor=ACT['maker'],selector={'kind':'direct_pay','action':'stage'},reason='synthetic document action revocation'))
rok=uid('canonical-revoke-operation')
check('canonical scoped operation revocation advances revision',lambda:increment('reviewer2','security',revop,request=rok))
check('canonical action revocation denies operation replay',lambda:api('maker','apply_operation',apply_body(b,p),False,'action grant denied',request=ak,expected=0))
def replay_revocation():
 before=external();out=api('reviewer2','security',revop,request=rok,expected=0);eq(out['revision'],before);eq(external(),before)
check('canonical signed scoped revocation replay is idempotent',replay_revocation)
check('canonical scoped document revocation advances revision',lambda:increment('reviewer2','security',revdoc))
check('canonical revoked document action denies stage',lambda:api('maker','document',dbody('stage',stage),False,'document action grant denied'))
check('canonical scoped revocation private audit is complete',lambda:eq(query('select count(*) from fs09_private.unified_revocation where i='+lit(I)),'2'))
check('canonical scoped revocation self-target denied',lambda:api('reviewer2','security',sbody('revoke_operation_grant',dict(actor=ACT['reviewer2'],selector={'action':'obligation'},reason='invalid self revoke')),False,'self revocation denied'))
check('canonical signed grant revocation advances revision',lambda:increment('reviewer2','security',sbody('revoke_grant',dict(actor=ACT['maker'],capability='stage'))))
check('canonical revoked grant denies prior exact financial replay',lambda:api('maker','apply_operation',apply_body(b,p),False,'scope or capability denied',request=ak,expected=0))
check('canonical signed session revocation advances revision',lambda:increment('reviewer2','security',sbody('revoke_session',dict(session=SID['verifier']))))
check('canonical revoked session denies proof replay',lambda:api('verifier','verify_operation',b,False,'inactive session',request=vk,expected=0))
check('canonical immutable event history matches revision',assert_history)
check('canonical event history denies owner update',lambda:query("set role fs09_owner; update fs09_private.unified_event set digest=decode(repeat('00',32),'hex')",ADMIN,False,'append-only history'))
# Restore the combined database in the same disposable cluster, without exporting fixture data.
def restore():
 import tempfile
 with tempfile.TemporaryDirectory(prefix='fs09d-restore-') as temp:
  archive=temp+'/combined.dump'
  subprocess.run(['pg_dump','-Fc','-f',archive],check=True,timeout=40)
  subprocess.run(['createdb','lmr_fs09d_restore'],check=True,timeout=10)
  try:
   subprocess.run(['pg_restore','--exit-on-error','-d','lmr_fs09d_restore',archive],check=True,timeout=40,stdout=subprocess.DEVNULL)
   t,m=auth('observer');sql='select fs09_api.report_v2('+','.join(map(lit,[t,m,I,S]))+')'
   rp=P.copy();rp[rp.index('-d')+1]='lmr_fs09d_restore'
   restored=subprocess.run(rp+['-U',CLIENT,'-c',sql],capture_output=True,text=True,check=True,timeout=15)
   eq(json.loads(restored.stdout),current_report())
   denied=subprocess.run(rp+['-U',CLIENT,'-c','select * from fs09_private.unified_event'],capture_output=True,text=True,timeout=15)
   assert denied.returncode and 'permission denied' in denied.stderr
  finally:subprocess.run(['dropdb','lmr_fs09d_restore'],check=True,timeout=15)
check('canonical integrated dump restore preserves report and denies raw access',restore)
print('FS09D CANONICAL NAMED CASES PASSED',N,flush=True)
print('FS09D FINAL EXTERNAL REVISION',external(),flush=True)
