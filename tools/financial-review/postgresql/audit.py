from test import *
import test as baseline
failures=[]; outcomes=[]
def attack(name, actor, action, p, reason):
    p={**p,'evidence':proof(actor)}
    before=rev()
    r=subprocess.run(P+['-U',actor,'-c',sqlcmd(actor,action,p,'audit-'+action+'-'+p['id'],before)],capture_output=True,text=True)
    blocked=r.returncode!=0
    if blocked:
        assert reason in r.stderr,(name,r.stderr)
        assert rev()==before and query(ADMIN,"select count(*) from finance_v2_review.evidence_use where id="+lit(p['evidence']))=='0'
    outcomes.append((name,blocked));print(('PASS DENIED ' if blocked else 'FAIL ACCEPTED ')+name,flush=True)
    if not blocked: failures.append(name)
    return blocked
def tamper(name,sql):
    r=subprocess.run(P+['-U',ADMIN,'-c',"begin; set local search_path=finance_v2_review,pg_catalog; "+sql+"; select reconcile('fixture'); rollback"],capture_output=True,text=True)
    blocked=r.returncode!=0
    if blocked: assert 'mismatch' in r.stderr,r.stderr
    outcomes.append((name,blocked));print(('PASS DETECTED ' if blocked else 'FAIL MISSED ')+name,flush=True)
    if not blocked: failures.append(name)
attack('A01 unknown command property','maker','obligation',{'id':'a-unknown','source':'a-unknown-source','quantity':'1','rate':'1','privilege':'review'},'unknown command property')
act('maker','obligation','a-o',source='a-source',quantity='1',rate='5000');act('maker','claim','a-cl',obligation='a-o',amount='5000');act('checker','collection','a-col',claim='a-cl')
act('checker','booklet','a-book',series='OR',first='000110',last='000111',custodian='custodian');act('custodian','ack_stock','a-book')
act('custodian','reserve','a-res',series='OR',serial='000110',collection='a-col');act('custodian','receipt','a-r',series='OR',serial='000110',collection='a-col',calibration='cal1');act('custodian','print_intent','a-r',device='LX310-fixture',intent='audit-int');act('custodian','print','a-r',intent='audit-int',outcome='confirmed',original=True,duplicate=True)
act('maker','batch','a-batch',receipts=['a-r']);obs={'000110':'issued','000111':'available'};act('custodian','count','a-count1',booklet='a-book',observations=obs)
blocked=attack('A02 submission during custody hold','maker','submit',{'id':'a-batch','packet':pkt('a-batch')},'receipt custody hold')
act('checker','review_count','a-count1')
if blocked: act('maker','submit','a-batch',packet=pkt('a-batch'))
act('maker','handover','a-batch',packet=pkt('a-batch'));doc('a-ack','ack','a-batch',5000,packet=pkt('a-batch'));review('a-ack')
doc('a-validation','validate','a-r',5000,packet=pkt('a-batch'));act('custodian','count','a-count2',booklet='a-book',observations=obs)
blocked=attack('A03 validation during custody hold','reviewer','review_document',{'id':'a-validation'},'validation denied')
act('checker','review_count','a-count2')
if blocked: review('a-validation')
act('maker','budget','a-future',amount='1000',year=str(int(day()[:4])+1));act('checker','approve_budget','a-future')
attack('A04 requisition against future-year budget','maker','request',{'id':'a-future-rq','budget':'a-future','amount':'1000'},'fiscal year')
act('maker','budget','a-budget',amount='10000',year=day()[:4]);act('checker','approve_budget','a-budget');act('maker','request','a-rq',budget='a-budget',amount='10000');act('checker','endorse','a-rq');doc('a-auth','authorize','a-rq',10000);review('a-auth')
doc('a-pending','direct_pay','a-rq',10000);doc('a-close','close_request','a-rq',10000)
attack('A05 closing request with unresolved funding document','reviewer','review_document',{'id':'a-close'},'unresolved request')
query(ADMIN,"insert into finance_v2_review.appointment values('fixture','parish','reviewer',current_date-1,current_date+2)")
doc('a-self-issuer','ack','a-batch',1,issuer='reviewer',packet=pkt('a-batch'))
act('maker','budget','a-bud2',amount='1000',year=day()[:4]);act('checker','approve_budget','a-bud2');act('maker','request','a-rq2',budget='a-bud2',amount='1000');act('checker','endorse','a-rq2');doc('a-self-auth','authorize','a-rq2',1000,issuer='reviewer')
attack('A06 reviewer is named external issuer','reviewer','review_document',{'id':'a-self-auth'},'independent current authority required')
tamper('A07 accepted direct payment document amount changed',"update document set amount=1 where i='fixture' and s='parish' and id='d9'")
tamper('A08 validated receipt becomes spoiled',"update receipt set print_state='spoiled' where i='fixture' and s='parish' and id='r1'")
tamper('A09 closed-through projection erased',"update institution set closed_through=null where id='fixture'")
print('AUDIT RESULTS '+json.dumps(outcomes),flush=True)
print('AUDIT TOTAL',len(outcomes),'DENIED/DETECTED',len(outcomes)-len(failures),'FAILURES',len(failures),flush=True)
if os.environ.get('FS08_AUDIT_STRICT')=='1' and failures: raise SystemExit(1)
