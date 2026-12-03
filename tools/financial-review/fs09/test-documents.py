"""Synthetic documentary integration tests. Reuse exact operational fixture setup, not inherited test cases."""
from pathlib import Path
src=Path('test-operations.py').read_text()
marker="p={'id':'c-ob'"
assert src.count(marker)==1
exec(compile(src.split(marker)[0],'inherited-operation-fixture-prefix','exec'))
subprocess.run(P+['-U',ADMIN,'-f','documents.REVIEW-ONLY.sql'],check=True,stdout=subprocess.DEVNULL)
query("insert into fs09_private.appointment select "+lit(I)+","+lit(S)+","+lit(ACT['issuer'])+",k,current_date-1,current_date+2,false from unnest(enum_range(null::fs09_private.doc_kind)) k where k<>'direct_pay'")
query("insert into fs09_private.grant_row values("+','.join(map(lit,[I,S,ACT['maker'],'cancel']))+",clock_timestamp()+interval '1 hour',false)")
grants={'maker':['stage','record','cancel'],'verifier':['verify'],'reviewer':['decide'],'reviewer2':['decide']}
for n,actions0 in grants.items():
 for action0 in actions0:
  query("insert into fs09_private.document_grant select "+','.join(map(lit,[I,S,ACT[n]]))+",k,"+lit(action0)+",clock_timestamp()+interval '1 hour',false from unnest(enum_range(null::fs09_private.doc_kind)) k")
query('insert into fs09_private.operation_grant values('+','.join(map(lit,[I,S,ACT['custodian'],'attest']))+",clock_timestamp()+interval '1 hour',false)")
def docsql(n,action,p,pack=None,key=None,expected=None,token=None):
 t,m=token or auth(n);l,c=expected or revisions()
 return 'select fs09_api.document_command('+','.join(map(lit,[t,m,I,S,key or str(uuid.uuid4())]))+','+str(l)+','+str(c)+','+lit(action)+','+lit(json.dumps(p))+'::jsonb,'+(lit(pack) if pack is not None else 'null')+')'
def dc(n,a,p,pack=None,ok=True,reason=None,**kw):
 before=revisions();out=query(docsql(n,a,p,pack,**kw),CLIENT,ok,reason)
 if not ok:eq(revisions(),before)
 return json.loads(out) if ok else out
def stage_doc(label,kind,target,amount,pack=None):
 e=uid('d-e:'+label);d=uid('d-d:'+label);raw=('synthetic source '+label).encode();ref='fs09d-fixture:'+label
 meta=dict(kind=kind,target=target,amount=str(amount),issuer=ACT['issuer'],issued=day(),ref=ref)
 dc('maker','stage',dict(meta,id=e,content_hex=raw.hex()),pack)
 dc('verifier','verify',dict(meta,id=e,digest=hashlib.sha256(raw).hexdigest()),pack)
 rec={k:v for k,v in meta.items() if k!='ref'}
 dc('maker','record',dict(rec,id=d,evidence=e,replaces=None),pack)
 return d
def decide(d,pack=None,status='accepted',n='reviewer',ok=True,reason=None,**kw):
 return dc(n,'decide',dict(id=d,status=status,reason='independent documentary decision'),pack,ok,reason,**kw)
def pair(d):
 return query('select coalesce((select status::text from fs09_private.disposition where doc='+lit(d)+"),'pending')||'|'||finance_v2_review.fs09d_disposition('fixture','parish',"+lit(d)+')')
def complete(label,kind,target,amount,pack=None):
 d=stage_doc(label,kind,target,amount,pack);decide(d,pack);eq(pair(d),'accepted|accepted');return d
ob=uid('d-ob');cl=uid('d-cl');col=uid('d-col');receipt_id=uid('d-receipt');batch_id=uid('d-batch')
go('maker','obligation',id=ob,source='d-ob-source',quantity='1',rate='10000')
go('maker','claim',id=cl,obligation=ob,amount='10000')
go('verifier','collection',id=col,claim=cl)
go('verifier','booklet',id='d-book',series='ORD',first='000001',last='000002',custodian='custodian')
go('custodian','ack_stock',id='d-book')
fields=['date','receivedFrom','amountInWords','amountInline','description','lineAmount','total','cashMark','cashAmount','checkMark','checkNumber','bank','checkAmount','receivedBy']
layout={'dx':0,'dy':0,'fields':[{'id':v,'x':300,'y':300+i*1000,'width':5000,'height':500} for i,v in enumerate(fields)]}
go('custodian','calibration',id='d-cal',device='doc-printer',layout=layout)
go('verifier','approve_calibration',id='d-cal',digest=query("select digest from finance_v2_review.calibration where id='d-cal'"),device='doc-printer',detached=True,original_legible=True,duplicate_legible=True,actual_scale=True)
go('custodian','reserve',id='d-res',series='ORD',serial='000001',collection=col);go('custodian','receipt',id=receipt_id,series='ORD',serial='000001',collection=col,calibration='d-cal')
go('custodian','print_intent',id=receipt_id,device='doc-printer',intent='d-int');go('custodian','print',id=receipt_id,intent='d-int',outcome='confirmed',original=True,duplicate=True)
go('maker','batch',id=batch_id,receipts=[receipt_id]);pk=packet(batch_id);go('maker','submit',id=batch_id,packet=pk);go('maker','handover',id=batch_id,packet=pk)
check('incorrect remittance packet denied at signed evidence intake',lambda:dc('maker','stage',dict(id=uid('bad-packet'),kind='ack',target=batch_id,amount='8000',issuer=ACT['issuer'],issued=day(),ref='bad-packet-ref',content_hex='6162'),'0'*64,False,'document packet mismatch'))
ack1=stage_doc('ack-partial','ack',batch_id,8000,pk)
check('document recorder cannot accept own acknowledgment',lambda:decide(ack1,pk,n='maker',ok=False,reason='document action grant denied'))
check('signed acknowledgment commits both stores',lambda:(decide(ack1,pk),eq(pair(ack1),'accepted|accepted')))
vd=stage_doc('validate','validate',receipt_id,10000,pk)
check('premature validation rolls back both stores',lambda:(decide(vd,pk,ok=False,reason='validation denied'),eq(pair(vd),'pending|pending')))
disc=uid('d-discrepancy');go('reviewer','discrepancy',id=disc,batch=batch_id,amount='2000');go('maker','respond',id=disc)
check('remaining acknowledgment',lambda:complete('ack-rest','ack',batch_id,2000,pk))
check('open discrepancy denies validation',lambda:(decide(vd,pk,ok=False,reason='validation denied'),eq(pair(vd),'pending|pending')))
check('signed discrepancy resolution',lambda:complete('resolve','resolve',disc,2000,pk))
check('signed receipt validation',lambda:(decide(vd,pk),eq(pair(vd),'accepted|accepted')))
check('remittance balances correct',lambda:eq(query('select handed||\'|\'||ack||\'|\'||validated from finance_v2_review.remittance where id='+lit(batch_id)),'10000|10000|10000'))
bu=uid('d-budget');request_id=uid('d-request')
go('maker','budget',id=bu,amount='20000',year=day()[:4]);go('verifier','approve_budget',id=bu)
go('maker','request',id=request_id,budget=bu,amount='20000');go('verifier','endorse',id=request_id)
check('signed requisition authorization',lambda:complete('authorize','authorize',request_id,20000))
rel=stage_doc('release','release',request_id,12000)
check('release before receipt confirmation denied atomically',lambda:(decide(rel,ok=False),eq(pair(rel),'pending|pending')))
check('signed release receipt attestation',lambda:go('custodian','attest',id=rel))
check('confirmed receipt cannot be rejected',lambda:(decide(rel,status='rejected',ok=False,reason='confirmed receipt requires exception review'),eq(pair(rel),'pending|pending')))
check('signed release accepted after attestation',lambda:(decide(rel),eq(pair(rel),'accepted|accepted')))
ex=uid('d-expense');ret=uid('d-return');go('custodian','expense',id=ex,release=rel,amount='9000');go('custodian','return',id=ret,release=rel,amount='3000')
check('signed liquidation',lambda:complete('liquidate','liquidate',ex,9000))
check('signed return acknowledgment',lambda:complete('return-ack','return_ack',ret,3000))
dp=stage_doc('direct-pay','direct_pay',request_id,5000)
key0=uid('doc-direct-pay-request');r=decide(dp,key=key0)
check('signed direct payment',lambda:eq(pair(dp),'accepted|accepted'))
check('exact documentary replay',lambda:eq(decide(dp,key=key0,expected=(0,0)),r))
check('documentary replay cannot change reason',lambda:dc('reviewer','decide',dict(id=dp,status='accepted',reason='changed reason'),key=key0,ok=False,reason='document replay conflict'))
reject=stage_doc('rejected-direct-pay','direct_pay',request_id,1)
check('rejection retains both documentary records',lambda:(decide(reject,status='rejected'),eq(pair(reject),'rejected|rejected')))
cancel=stage_doc('cancelled-direct-pay','direct_pay',request_id,1)
check('recorder cancellation retains both documentary records',lambda:(dc('maker','cancel',dict(id=cancel,reason='duplicate paperwork')),eq(pair(cancel),'cancelled|cancelled')))
check('terminal rejection cannot be accepted',lambda:(decide(reject,ok=False),eq(pair(reject),'rejected|rejected')))
check('closure excludes terminal rejected/cancelled records',lambda:complete('close','close_request',request_id,6000))
check('final approved budget exact actual and commitment',lambda:eq(query("select actual||'|'||committed from finance_v2_review.budget where id="+lit(bu)),'14000|0'))
check('all nine kinds exercised with accepted disposition',lambda:eq(query("select count(distinct d.kind) from fs09_private.document d join fs09_private.evidence_packet ep on (ep.i,ep.s,ep.evidence_id)=(d.i,d.s,d.evidence_id) join fs09_private.disposition ds on (ds.i,ds.s,ds.doc)=(d.i,d.s,d.id) where ds.status='accepted'"),'9'))
check('old direct-pay bridge inaccessible in combined documentary fixture',lambda:query("select fs09_api.apply_direct_pay('x','x',null,null,null,0,0,null,'x')",CLIENT,False,'permission denied'))
check('private document helper inaccessible',lambda:query("select finance_v2_review.fs09d_lock('fixture')",CLIENT,False,'permission denied'))
check('authoritative ledger reconciles',lambda:eq(query("select finance_v2_review.reconcile('fixture')"),'t'))
check('integrated documentary linkage reconciles',lambda:report())
def revoked_verification_replay():
 query("update fs09_private.session set revoked=true where id="+lit(SID['verifier']))
 decide(dp,key=key0,expected=(0,0),ok=False,reason='document verifier authority inactive')
 query("update fs09_private.session set revoked=false where id="+lit(SID['verifier']))
check('revoked document verifier blocks accepted replay',revoked_verification_replay)
def tamper_reviewer():
 query("begin; update finance_v2_review.document set reviewer='reviewer2' where id="+lit(dp)+"; select fs09_private.assert_document_log("+lit(I)+","+lit(S)+"); rollback",ADMIN,False,'integrated documentary linkage mismatch')
check('privileged documentary reviewer substitution detected',tamper_reviewer)
# Second budget allows real concurrent review tests without touching the settled request.
b2=uid('d-budget-2');rq2=uid('d-request-2')
go('maker','budget',id=b2,amount='10000',year=day()[:4]);go('verifier','approve_budget',id=b2)
go('maker','request',id=rq2,budget=b2,amount='10000');go('verifier','endorse',id=rq2)
complete('authorize2','authorize',rq2,10000)
race_doc=stage_doc('doc-race','direct_pay',rq2,1000)
def race_decisions():
 before=revisions();p0=dict(id=race_doc,status='accepted',reason='independent race')
 sqls=[docsql(n,'decide',p0,expected=before) for n in ['reviewer','reviewer2']]
 def run(sql):return subprocess.run(P+['-U',CLIENT,'-c','begin; '+sql+'; select pg_sleep(0.2); commit'],capture_output=True,text=True,timeout=20)
 with concurrent.futures.ThreadPoolExecutor(2) as pool:rs=list(pool.map(run,sqls))
 eq(sorted(x.returncode for x in rs),[0,1]);assert 'stale documentary revision' in next(x.stderr for x in rs if x.returncode)
 eq(pair(race_doc),'accepted|accepted');eq(query("select count(*) from finance_v2_review.direct_pay where id="+lit(race_doc)),'1')
 loser=['reviewer','reviewer2'][next(i for i,x in enumerate(rs) if x.returncode)]
 decide(race_doc,n=loser,ok=False,reason='duplicate key')
check('two independent reviewers race on one documentary decision',race_decisions)
wait_doc=stage_doc('doc-wait','direct_pay',rq2,1000)
def doc_wait(mode):
 before=revisions();pp=dict(id=wait_doc,status='accepted',reason='independent wait')
 if mode=='expiry':
  query("update finance_v2_review.capability set expires=clock_timestamp()+interval '2 seconds' where actor='reviewer2' and cap='review'")
  update='';err='ledger documentary capability denied'
 else:
  update="; update fs09_private.document_grant set revoked=true where i="+lit(I)+" and s="+lit(S)+" and actor="+lit(ACT['reviewer2'])+" and kind='direct_pay' and action='decide'";err='document action grant denied'
 admin=subprocess.Popen(P+['-U',ADMIN,'-c',"begin; select id from fs09_private.institution where id="+lit(I)+" for update; select pg_sleep(3)"+update+"; commit"],stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=True)
 end=time.monotonic()+4
 while time.monotonic()<end:
  if int(query("select count(*) from pg_stat_activity where pid<>pg_backend_pid() and wait_event='PgSleep' and query like '%select id from fs09_private.institution%'"))>0:break
  time.sleep(.05)
 else:raise AssertionError('administrator lock not observed')
 client=subprocess.Popen(P+['-U',CLIENT,'-c',docsql('reviewer2','decide',pp,expected=before)],stdout=subprocess.PIPE,stderr=subprocess.PIPE,text=True)
 blocked=False;end=time.monotonic()+1.3
 while time.monotonic()<end:
  if int(query("select count(*) from pg_stat_activity where usename='fs09_fixture' and wait_event_type='Lock'"))>0:blocked=True;break
  time.sleep(.05)
 ao,ae=admin.communicate(timeout=10);co,ce=client.communicate(timeout=10)
 assert admin.returncode==0 and blocked and client.returncode!=0 and err in ce,(ao,ae,co,ce,blocked)
 eq(revisions(),before);eq(pair(wait_doc),'pending|pending')
 query("update finance_v2_review.capability set expires=clock_timestamp()+interval '1 hour' where actor='reviewer2' and cap='review'")
 query("update fs09_private.document_grant set revoked=false where actor="+lit(ACT['reviewer2'])+" and kind='direct_pay' and action='decide'")
check('document action revocation during observed lock wait',lambda:doc_wait('revocation'))
check('legacy review permission expiry during observed lock wait',lambda:doc_wait('expiry'))
# Exercise remaining operational actions against a fresh receipt and inventory.
ob2=uid('d-ob2');cl2=uid('d-cl2');col2=uid('d-col2');rec2=uid('d-rec2')
go('maker','obligation',id=ob2,source='d-ob2-source',quantity='1',rate='500')
go('maker','claim',id=cl2,obligation=ob2,amount='500');go('verifier','collection',id=col2,claim=cl2)
go('verifier','booklet',id='d-book2',series='ORD',first='000003',last='000004',custodian='custodian');go('custodian','ack_stock',id='d-book2')
check('authenticated stock flag',lambda:go('verifier','flag',id='d-flag',series='ORD',serial='000004',status='missing'))
check('authenticated full inventory count',lambda:go('custodian','count',id='d-count',booklet='d-book2',observations={'000003':'available','000004':'available'}))
check('independent inventory review',lambda:go('verifier','review_count',id='d-count'))
check('inventory hold resolved against actual serial status',lambda:go('verifier','resolve_count',id='d-count',observations={'000003':'available','000004':'missing'}))
go('custodian','reserve',id='d-res2',series='ORD',serial='000003',collection=col2);go('custodian','receipt',id=rec2,series='ORD',serial='000003',collection=col2,calibration='d-cal')
go('custodian','print_intent',id=rec2,device='doc-printer',intent='d-int2');go('custodian','print',id=rec2,intent='d-int2',outcome='uncertain',original=False,duplicate=False)
check('independent authenticated print recovery',lambda:go('verifier','recover_print',id=rec2,intent='d-int2',outcome='confirmed',original=True,duplicate=True))
check('authenticated calibration retirement',lambda:go('verifier','retire_calibration',id='d-cal'))
check('final combined authoritative reconciliation',lambda:report())
print('FS09C DOCUMENT NAMED CASES PASSED',N,flush=True)
print('FS09C DOCUMENT FINAL REPORT',json.dumps(report(),sort_keys=True),flush=True)
