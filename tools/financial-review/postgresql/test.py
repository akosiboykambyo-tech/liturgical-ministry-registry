"""Synthetic tests; each query is a separate libpq connection. No external URLs."""
import subprocess,json,hashlib,concurrent.futures,os,datetime
assert os.environ['PGDATABASE']=='lmr_fs08_disposable' and os.environ['PGHOST'].startswith('/tmp/lmr-fs08-disposable.') and os.environ['PGPORT']=='55438'
ADMIN=os.environ['PGUSER']; P=['psql','-X','-h',os.environ['PGHOST'],'-p','55438','-d','lmr_fs08_disposable','-At','-v','ON_ERROR_STOP=1']
assert ADMIN not in ['maker','checker','custodian','reviewer','observer']
def query(actor,sql,ok=True,reason=None):
 r=subprocess.run(P+['-U',actor,'-c',sql],capture_output=True,text=True)
 if (r.returncode==0)!=ok or (not ok and reason and reason not in r.stderr): raise AssertionError((actor,sql,r.stdout,r.stderr))
 return r.stdout.strip() if ok else r.stderr.strip()
def lit(s): return "'"+str(s).replace("'","''")+"'"
def rev(): return int(query(ADMIN,"select revision from finance_v2_review.institution where id='fixture'"))
def sqlcmd(a,action,p,key,expected,scope='parish',institution='fixture'):
 return 'select finance_v2_review.execute_command('+','.join([lit(institution),lit(scope),lit(key),str(expected),lit(action),lit(json.dumps(p))+"::jsonb"])+')'
def cmd(a,action,p,key=None,expected=None,ok=True,scope='parish',institution='fixture',reason=None):
 return query(a,sqlcmd(a,action,p,key or action+'-'+p['id'],rev() if expected is None else expected,scope,institution),ok,reason)
counter=0; passed=0
def proof(a,ref=None):
 global counter
 counter+=1
 e='ev'+str(counter)
 cmd(a,'evidence',{'id':e,'digest':hashlib.sha256(e.encode()).hexdigest(),'ref':ref or e})
 return e
def act(a,action,id,ok=True,reason=None,**p):
 p.update(id=id,evidence=proof(a));return cmd(a,action,p,ok=ok,reason=reason)
def check(n,f):
 global passed
 f();passed+=1;print('PASS '+n,flush=True)
def equal(a,b): assert a==b,(a,b)
def day():return query(ADMIN,"select (now() at time zone 'Asia/Manila')::date")
def doc(id,kind,target,amount,issuer='curia-fixture',ok=True,packet=None):
 return act('maker','document',id,ok=ok,kind=kind,target=target,amount=str(amount),issuer=issuer,issued=day(),**({'packet':packet} if packet else {}))
def review(id,ok=True,a='reviewer'):return act(a,'review_document',id,ok=ok)
def digest(t,id):return query(ADMIN,f"select digest from finance_v2_review.{t} where i='fixture' and s='parish' and id="+lit(id))
def pkt(id):return query(ADMIN,"select packet_digest from finance_v2_review.remittance where i='fixture' and s='parish' and id="+lit(id))
def race(commands):
 with concurrent.futures.ThreadPoolExecutor(2) as pool:
  results=list(pool.map(lambda z: subprocess.run(P+['-U',z[0],'-c',z[1]],capture_output=True,text=True),commands))
 return results
check('observer cannot post',lambda:cmd('observer','claim',{'id':'denied'},ok=False,reason='denied'))
check('outsider cannot report',lambda:query('outsider',"select finance_v2_review.report('fixture','parish')",False,'report denied'))
check('observer cannot cross scope',lambda:query('observer',"select finance_v2_review.report('fixture','second')",False,'report denied'))
check('direct table read denied',lambda:query('maker','select * from finance_v2_review.evidence',False,'permission denied'))
check('internal helper execution denied',lambda:query('maker',"select finance_v2_review.require_ok(true,'x')",False,'permission denied'))
check('cross institution denied',lambda:cmd('maker','evidence',{'id':'x','digest':'a'*64,'ref':'x'},institution='other',ok=False,reason='denied'))
check('obligation',lambda:act('maker','obligation','o1',source='fixture-source-1',quantity='100',rate='5000'))
check('short claim rejected',lambda:act('maker','claim','bad',obligation='o1',amount='499999',ok=False,reason='full cash only'))
check('exact claim',lambda:act('maker','claim','c1',obligation='o1',amount='500000'))
check('collection',lambda:act('checker','collection','col1',claim='c1'))
check('duplicate collection denied',lambda:act('checker','collection','coldup',claim='c1',ok=False,reason='duplicate key'))
check('booklet',lambda:act('checker','booklet','b1',series='OR',first='000104',last='000105',custodian='custodian'))
check('overlapping serial denied',lambda:act('checker','booklet','b2',series='OR',first='000105',last='000106',custodian='custodian',ok=False,reason='duplicate key'))
check('serial width denied',lambda:act('checker','booklet','b3',series='OR',first='106',last='107',custodian='custodian',ok=False,reason='series width'))
check('unacknowledged stock denied',lambda:act('custodian','reserve','res1',series='OR',serial='000104',collection='col1',ok=False,reason='stock not available'))
check('custody acknowledgment',lambda:act('custodian','ack_stock','b1'))
check('count discrepancy',lambda:act('custodian','count','cnt1',booklet='b1',observations={'000104':'available','000105':'missing'}))
check('held stock denies reservation',lambda:act('custodian','reserve','res1',series='OR',serial='000104',collection='col1',ok=False,reason='stock not available'))
check('count review',lambda:act('checker','review_count','cnt1'))
check('resolution rejects incorrect stock',lambda:act('checker','resolve_count','cnt1',observations={'000104':'available','000105':'missing'},ok=False,reason='resolution must match'))
check('count resolution',lambda:act('checker','resolve_count','cnt1',observations={'000104':'available','000105':'available'}))
fields=['date','receivedFrom','amountInWords','amountInline','description','lineAmount','total','cashMark','cashAmount','checkMark','checkNumber','bank','checkAmount','receivedBy']
layout={'dx':0,'dy':0,'fields':[{'id':v,'x':300,'y':300+i*1000,'width':5000,'height':500} for i,v in enumerate(fields)]}
bad=json.loads(json.dumps(layout));bad['fields'][1]['y']=300
check('overlapping geometry rejected',lambda:act('custodian','calibration','badcal',device='LX310-fixture',layout=bad,ok=False,reason='overlap'))
check('calibration draft',lambda:act('custodian','calibration','cal1',device='LX310-fixture',layout=layout))
check('unapproved calibration denied',lambda:act('custodian','receipt','r1',series='OR',serial='000104',collection='col1',calibration='cal1',ok=False,reason='issuance denied'))
check('calibration approved',lambda:act('checker','approve_calibration','cal1',digest=digest('calibration','cal1'),device='LX310-fixture',detached=True,original_legible=True,duplicate_legible=True,actual_scale=True))
check('reserve',lambda:act('custodian','reserve','res1',series='OR',serial='000104',collection='col1'))
check('duplicate reservation denied',lambda:act('custodian','reserve','res2',series='OR',serial='000105',collection='col1',ok=False,reason='duplicate key'))
check('receipt',lambda:act('custodian','receipt','r1',series='OR',serial='000104',collection='col1',calibration='cal1'))
check('print without intent denied',lambda:act('custodian','print','r1',intent='int1',outcome='confirmed',original=True,duplicate=True,ok=False,reason='print outcome denied'))
check('print intent',lambda:act('custodian','print_intent','r1',device='LX310-fixture',intent='int1'))
check('uncertain print',lambda:act('custodian','print','r1',intent='int1',outcome='uncertain',original=False,duplicate=False))
check('uncertain receipt cannot remit',lambda:act('maker','batch','m1',receipts=['r1'],ok=False,reason='receipt not confirmed'))
check('independent print recovery',lambda:act('checker','recover_print','r1',intent='int1',outcome='confirmed',original=True,duplicate=True))
check('prepare batch',lambda:act('maker','batch','m1',receipts=['r1']))
check('duplicate batch allocation denied',lambda:act('maker','batch','m2',receipts=['r1'],ok=False,reason='duplicate key'))
check('tampered packet denied',lambda:act('maker','submit','m1',packet='0'*64,ok=False,reason='submission denied'))
check('submit',lambda:act('maker','submit','m1',packet=pkt('m1')))
check('handover',lambda:act('maker','handover','m1',packet=pkt('m1')))
check('unappointed authority denied',lambda:doc('bad-doc','ack','m1',100,'unknown',False,packet=pkt('m1')))
check('partial acknowledgment document',lambda:doc('d1','ack','m1',480000,packet=pkt('m1')))
check('partial acknowledgment review',lambda:review('d1'))
check('premature validation document',lambda:doc('d2','validate','r1',500000,packet=pkt('m1')))
check('premature validation denied',lambda:review('d2',False))
check('discrepancy',lambda:act('reviewer','discrepancy','disc1',batch='m1',amount='20000'))
check('COWL response',lambda:act('maker','respond','disc1'))
check('remaining acknowledgment document',lambda:doc('d3','ack','m1',20000,packet=pkt('m1')))
check('remaining acknowledgment',lambda:review('d3'))
check('discrepancy blocks validation',lambda:review('d2',False))
check('resolution document',lambda:doc('d4','resolve','disc1',20000,packet=pkt('m1')))
check('resolution',lambda:review('d4'))
check('receipt validation',lambda:review('d2'))
check('budget draft',lambda:act('maker','budget','bu1',amount='300000',year=day()[:4]))
check('budget approved',lambda:act('checker','approve_budget','bu1'))
check('requisition',lambda:act('maker','request','rq1',budget='bu1',amount='300000'))
check('endorsement',lambda:act('checker','endorse','rq1'))
check('authorization document',lambda:doc('d5','authorize','rq1',300000))
check('authorization',lambda:review('d5'))
check('release document',lambda:doc('d6','release','rq1',200000))
check('release without receipt denied',lambda:review('d6',False))
check('receipt attestation',lambda:act('custodian','attest','d6'))
check('actual release',lambda:review('d6'))
check('expense',lambda:act('custodian','expense','ex1',release='d6',amount='150000'))
check('overspend denied',lambda:act('custodian','expense','badex',release='d6',amount='50001',ok=False,reason='release balance'))
check('return',lambda:act('custodian','return','ret1',release='d6',amount='50000'))
check('liquidation document',lambda:doc('d7','liquidate','ex1',150000))
check('liquidation',lambda:review('d7'))
check('return ack document',lambda:doc('d8','return_ack','ret1',50000))
check('return acknowledgment',lambda:review('d8'))
check('direct pay document',lambda:doc('d9','direct_pay','rq1',50000))
check('direct pay',lambda:review('d9'))
check('closure document',lambda:doc('d10','close_request','rq1',100000))
check('closure',lambda:review('d10'))
def report():
 r=json.loads(query('observer',"select finance_v2_review.report('fixture','parish')"));equal(r['collected'],'500000');equal(r['validated'],'500000');equal(r['actual'],'200000');equal(r['committed'],'0');equal(r['curia_balance'],None);assert all(v=='0' for v in r['trial'].values()),r;print(json.dumps(r,sort_keys=True))
check('independent report arithmetic',report)
def revision_race():
 e1=proof('maker');e2=proof('maker');expected=rev();ps=[{'id':'race1','source':'race-source1','quantity':'1','rate':'1','evidence':e1},{'id':'race2','source':'race-source2','quantity':'1','rate':'1','evidence':e2}];rs=race([('maker',sqlcmd('maker','obligation',p,p['id'],expected)) for p in ps]);equal(sorted(r.returncode for r in rs),[0,1]);assert 'stale revision' in next(r.stderr for r in rs if r.returncode);equal(rev(),expected+1)
check('two-connection revision race',revision_race)
def identical_race():
 p={'id':'replay-e','digest':'f'*64,'ref':'replay-ref'};expected=rev();sql=sqlcmd('maker','evidence',p,'replay',expected);rs=race([('maker',sql),('maker',sql)]);equal([r.returncode for r in rs],[0,0]);equal(rs[0].stdout,rs[1].stdout);equal(rev(),expected+1);cmd('maker','evidence',{**p,'ref':'changed'},key='replay',ok=False,reason='replay conflict')
check('two-connection identical replay and conflict',identical_race)
check('duplicate external reference',lambda:cmd('maker','evidence',{'id':'refdup','digest':'e'*64,'ref':'replay-ref'},ok=False,reason='duplicate key'))
check('direct journal mutation denied',lambda:query('checker',"update finance_v2_review.journal set amount=1",False,'permission denied'))
def mismatch():
 before=query(ADMIN,"select count(*) from finance_v2_review.journal");query(ADMIN,"begin; set local search_path=finance_v2_review,pg_catalog; insert into command_log(i,actor,k,s,action,payload,revision) values('fixture',session_user,'invalid','parish','bad','{}',99999); insert into journal values('fixture','parish',99999,'collection','bad',current_date,1,session_user,'invalid'); insert into journal_line values('fixture','parish',99999,'D','1100',1),('fixture','parish',99999,'C','1200',1); commit",False,'journal mismatch');equal(query(ADMIN,"select count(*) from finance_v2_review.journal"),before)
check('balanced wrong accounts rollback at commit',mismatch)
def revoke_replay():
 p={'id':'replay-e','digest':'f'*64,'ref':'replay-ref'};query(ADMIN,"update finance_v2_review.capability set revoked=true where actor='maker' and cap='evidence'");cmd('maker','evidence',p,key='replay',ok=False,reason='denied');query(ADMIN,"update finance_v2_review.capability set revoked=false where actor='maker' and cap='evidence'")
check('revoked replay rejected',revoke_replay)
check('period close current day denied',lambda:act('closer','close','close1',through=day(),ok=False,reason='close denied'))
yesterday=str(datetime.date.fromisoformat(day())-datetime.timedelta(days=1))
check('prior period close',lambda:act('closer','close','close1',through=yesterday))
def backdate():
 query(ADMIN,"begin; set local search_path=finance_v2_review,pg_catalog; insert into command_log(i,actor,k,s,action,payload,revision) values('fixture',session_user,'old','parish','bad','{}',99999); insert into journal values('fixture','parish',99999,'collection','old',"+lit(yesterday)+",1,session_user,'old'); commit",False,'period closed')
check('closed period direct posting rejected',backdate)
check('post-close report',report)

# Real competing psql sessions; the winner holds its transaction open briefly.
# A fresh-revision retry must also fail the domain invariant, not just the revision check.
def compete(action,pairs,loser_reason):
 prepared=[]
 for actor,p in pairs:
  p={**p,'evidence':proof(actor)}
  prepared.append((actor,p))
 expected=rev()
 cmds=[(a,'begin; '+sqlcmd(a,action,p,action+'-'+p['id'],expected)+'; select pg_sleep(0.20); commit') for a,p in prepared]
 rs=race(cmds);equal(sorted(r.returncode for r in rs),[0,1]);equal(rev(),expected+1)
 loser=next(i for i,r in enumerate(rs) if r.returncode);assert 'stale revision' in rs[loser].stderr,rs[loser].stderr
 a,p=prepared[loser];before=rev();cmd(a,action,p,ok=False,reason=loser_reason);equal(rev(),before)
 equal(query(ADMIN,"select count(*) from finance_v2_review.evidence_use where id="+lit(p['evidence'])),'0')
 return prepared[1-loser][1]

def money_races():
 act('maker','obligation','o2',source='race-source-collection',quantity='1',rate='5000')
 act('maker','claim','c2',obligation='o2',amount='5000')
 col=compete('collection',[('checker',{'id':'col2a','claim':'c2'}),('checker',{'id':'col2b','claim':'c2'})],'duplicate key')['id']
 act('checker','booklet','b4',series='OR',first='000106',last='000107',custodian='custodian');act('custodian','ack_stock','b4')
 ser=compete('reserve',[('custodian',{'id':'res2a','series':'OR','serial':'000106','collection':col}),('custodian',{'id':'res2b','series':'OR','serial':'000107','collection':col})],'duplicate key')['serial']
 act('custodian','receipt','r2',series='OR',serial=ser,collection=col,calibration='cal1')
 observations={'000106':'issued' if ser=='000106' else 'available','000107':'issued' if ser=='000107' else 'available'}
 act('custodian','count','cnt2',booklet='b4',observations=observations)
 act('custodian','print_intent','r2',device='LX310-fixture',intent='int2',ok=False,reason='print intent denied')
 act('checker','review_count','cnt2');act('custodian','print_intent','r2',device='LX310-fixture',intent='int2');act('custodian','print','r2',intent='int2',outcome='confirmed',original=True,duplicate=True)
 batch=compete('batch',[('maker',{'id':'m2a','receipts':['r2']}),('maker',{'id':'m2b','receipts':['r2']})],'duplicate key')['id']
 act('maker','submit',batch,packet=pkt(batch));act('custodian','count','cnt3',booklet='b4',observations=observations)
 act('maker','handover',batch,packet=pkt(batch),ok=False,reason='receipt custody hold');act('checker','review_count','cnt3');act('maker','handover',batch,packet=pkt(batch))
 doc('race-ack-a','ack',batch,5000,packet=pkt(batch));doc('race-ack-b','ack',batch,5000,packet=pkt(batch))
 compete('review_document',[('reviewer',{'id':'race-ack-a'}),('reviewer2',{'id':'race-ack-b'})],'acknowledgment denied')
 doc('race-validation-a','validate','r2',5000,packet=pkt(batch));doc('race-validation-b','validate','r2',5000,packet=pkt(batch))
 compete('review_document',[('reviewer',{'id':'race-validation-a'}),('reviewer2',{'id':'race-validation-b'})],'validation denied')
 equal(query(ADMIN,"select count(*) from finance_v2_review.collection where claim_id='c2'"),'1')
 equal(query(ADMIN,"select count(*) from finance_v2_review.inspection where receipt_id='r2'"),'1')
check('five financial contention races with fresh-revision retry and stock holds',money_races)

def expense_races():
 act('maker','budget','bu2',amount='100000',year=day()[:4]);act('checker','approve_budget','bu2')
 for k in ['a','b']:
  act('maker','request','rq2'+k,budget='bu2',amount='100000');act('checker','endorse','rq2'+k);doc('race-auth-'+k,'authorize','rq2'+k,100000)
 auth=compete('review_document',[('reviewer',{'id':'race-auth-a'}),('reviewer2',{'id':'race-auth-b'})],'budget exhausted')['id'];rq='rq2'+auth[-1]
 doc('race-release','release',rq,100000);act('custodian','attest','race-release');review('race-release')
 ex=compete('expense',[('custodian',{'id':'race-ex-a','release':'race-release','amount':'70000'}),('custodian',{'id':'race-ex-b','release':'race-release','amount':'70000'})],'release balance')['id']
 act('custodian','return','race-return',release='race-release',amount='30000')
 doc('race-liq-a','liquidate',ex,70000);doc('race-liq-b','liquidate',ex,70000)
 compete('review_document',[('reviewer',{'id':'race-liq-a'}),('reviewer2',{'id':'race-liq-b'})],'liquidation denied')
 doc('race-return-doc','return_ack','race-return',30000);review('race-return-doc');doc('race-close','close_request',rq,30000);review('race-close')
 equal(query(ADMIN,"select actual||'|'||committed from finance_v2_review.budget where id='bu2'"),'70000|0')
check('three expenditure contention races with fresh-revision retry',expense_races)

def final_report():
 r=json.loads(query('observer',"select finance_v2_review.report('fixture','parish')"));equal(r['collected'],'505000');equal(r['validated'],'505000');equal(r['actual'],'270000');equal(r['budget'],'400000');equal(r['committed'],'0');assert all(v=='0' for v in r['trial'].values()),r;print('FINAL REPORT '+json.dumps(r,sort_keys=True))
check('combined final financial report',final_report)
check('client cannot impersonate owner role',lambda:query('maker','set role fs08_owner',False,'permission denied'))
check('temporary relation cannot shadow report',lambda:query('outsider',"create temp table capability(actor name,cap text); select finance_v2_review.report('fixture','parish')",False,'report denied'))
print('TOTAL SQL CASES PASSED',passed,flush=True)
