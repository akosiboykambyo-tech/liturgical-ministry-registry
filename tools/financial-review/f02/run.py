"""F02 one-shot controlled hosted validation; never execute locally or on managed systems."""
import base64, collections, hashlib, importlib.util, json, os, pathlib, re, subprocess, sys, tempfile
P=pathlib.Path
ROOT=P(__file__).resolve().parents[3]
CANDIDATE='8749931ff92ccb1d149000a30b5f01c0a54ccacf'
PARENT='688ee1fd552da3c61d514ee53d643e31a4fd5ade'
BRANCH='feature/p2-financial-stewardship-v2'
REPO='akosiboykambyo-tech/liturgical-ministry-registry'
PATHS=['M\t.github/workflows/fs09d-01r.yml','M\t.github/workflows/fs09d-provider.yml','A\ttools/financial-review/f02/key-guard.py','A\ttools/financial-review/f02/run.py']
F07_RUN='9fbe348eddaf7648da6385f038d7177bcf1b2c795fb35baa97f8ffba71d9fc53'
F07_PINS='5071ab730212701188db164d1c9e7f625202f1753d7be8318b87582b8e6b8c68'
def check(ok,msg):
    if not ok:raise RuntimeError(msg)
def sha(b):return hashlib.sha256(b).hexdigest()
def load(path,name,digest=None):
    if digest:check(sha(path.read_bytes())==digest,'dependency hash mismatch '+name)
    s=importlib.util.spec_from_file_location(name,path);m=importlib.util.module_from_spec(s);s.loader.exec_module(m);return m
def validate_event(e,event,head,parents,delta):
    check(e.get('GITHUB_ACTIONS')=='true' and e.get('RUNNER_ENVIRONMENT')=='github-hosted' and e.get('RUNNER_OS')=='Linux' and e.get('RUNNER_ARCH')=='X64','hosted Linux x64 required')
    check(e.get('GITHUB_REPOSITORY')==REPO and e.get('GITHUB_REF')=='refs/heads/'+BRANCH,'wrong branch/repository')
    check(e.get('GITHUB_EVENT_NAME')=='push' and e.get('GITHUB_RUN_ATTEMPT')=='1','no dispatch/retry')
    check(event.get('repository',{}).get('full_name')==REPO and event['repository'].get('private') is False,'public repo required')
    check(event.get('before')==PARENT and event.get('after')==head==e.get('GITHUB_SHA')==e.get('GITHUB_WORKFLOW_SHA'),'wrong carrier event')
    check(parents==[PARENT] and sorted(delta)==sorted(PATHS),'incorrect parent/delta')
    check(all(event.get(k) is False for k in ('forced','created','deleted')),'expected fast-forward existing branch')
    check(re.fullmatch(r'\d+',e.get('GITHUB_RUN_ID','')) is not None and e['GITHUB_RUN_ID'] not in ('50949426425','50951404911','51081947318'),'invalid/reused run ID')
def preflight(f,work,mode):
    check(os.geteuid()!=0,'unprivileged runner required')
    e=os.environ;event=json.loads(P(e['GITHUB_EVENT_PATH']).read_text())
    head=f.git('rev-parse','HEAD').decode().strip()
    parents=f.git('rev-list','--parents','-n','1',head).decode().split()[1:]
    delta=f.git('diff','--name-status','--no-renames',PARENT,head).decode().splitlines()
    validate_event(e,event,head,parents,delta)
    check(f.PIN['candidate']==CANDIDATE and f.PIN['branch']==BRANCH and f.PIN['repository']==REPO,'pin identity mismatch')
    check(f.git('merge-base',CANDIDATE,PARENT).decode().strip()==CANDIDATE,'candidate not ancestor')
    for path in ('vercel.json','tools/financial-review/f07/run.py','tools/financial-review/f07/pins.json','tools/financial-review/fs09/e02-provider-workflow.REVIEW-ONLY.yml'):
        check(f.git('show',PARENT+':'+path)==f.git('show',head+':'+path),'baseline changed '+path)
    vc=f.git('show',head+':vercel.json')
    check(f.blob(vc)==f.PIN['vercel_blob'] and json.loads(vc)['git']['deploymentEnabled']=={BRANCH:False,'chore/agency-studio-integration':False},'deployment exclusions changed')
    src=work/'src';src.mkdir()
    check(len(f.PIN['blobs'])==179,'179 input blob pins required')
    for n,want in f.PIN['blobs'].items():
        p=P(n);check(not p.is_absolute() and '..' not in p.parts,'unsafe path')
        path='tools/financial-review/'+n
        b=f.git('cat-file','blob',CANDIDATE+':'+path)
        check(f.blob(b)==want and f.git('cat-file','blob',head+':'+path)==b,'input mismatch '+n)
        dest=src/p;dest.parent.mkdir(parents=True,exist_ok=True);dest.write_bytes(b)
    count=0
    for n in f.MANIFESTS:
        p=src/n
        for line in p.read_text().splitlines():
            h,name=line.split(maxsplit=1);rel=P(name)
            check(not rel.is_absolute() and '..' not in rel.parts,'unsafe manifest path')
            check(sha((p.parent/rel).read_bytes())==h,'manifest mismatch '+n);count+=1
    check(count==40,'40 manifest entries required')
    f.emit_json('f02-provenance.json',{'mode':mode,'candidate':CANDIDATE,'carrier':head,'workflow_sha':e['GITHUB_WORKFLOW_SHA'],'run_id':e['GITHUB_RUN_ID'],'attempt':1,'previous_carrier':PARENT,'paths':delta,'verified_blobs':179,'verified_manifest_entries':40,'f07_runner_sha256':F07_RUN,'f07_pins_sha256':F07_PINS})
    return src
def key_and_packages(f,guard,work,env):
    raw=work/'live-pgdg.asc';export=work/'approved-pgdg.gpg'
    f.download(f.PIN['pgdg']['url'],raw,limit=90,env=env)
    guard.export_key(raw,export)
    # Prove equality before running the exact F07 isolated package provisioner,
    # which installs the embedded approved public key (binary equal to fresh export).
    verify=work/'verify-export';verify.mkdir()
    embedded=f.verified_key(verify,'pgdg',f.PGDG_ARMOR_B64,f.PGDG_ARMOR_SHA256,f.PGDG_FINGERPRINT,env)
    check(embedded.read_bytes()==export.read_bytes(),'fresh pinned public export does not equal isolated apt key')
    f.emit_json('f02-key-guard.json',{'download_sha256':sha(raw.read_bytes()),'export_sha256':sha(export.read_bytes()),'fingerprint':f.PGDG_FINGERPRINT,'fresh_equals_embedded':True})
    f.provision_pg(work,env)
    installed=P('/etc/apt')/('f07-isolated-'+os.environ['GITHUB_RUN_ID'])/'pgdg.gpg'
    f.protected_path(installed,'file')
    check(installed.read_bytes()==export.read_bytes(),'installed isolated key mismatch')
def canonical(f,src,env):
    pg=P('/usr/lib/postgresql/18/bin')
    env=env|{'PG_BIN':str(pg),'PATH':str(pg)+':'+env['PATH'],'FS08_AUDIT_STRICT':'1'}
    check(f.runner_postgres_count()==0,'unexpected prior postgres')
    r=f.call(['timeout','-k','15','240','bash','fs09/run-canonical.sh',str(src/'postgresql')],cwd=src,env=env,limit=265,okay=False)
    count=f.runner_postgres_count()
    f.emit('f02-canonical.log',r.stdout);f.emit_json('f02-canonical-exit.json',{'exit':r.returncode,'runner_user_postgres_after':count})
    check(r.returncode==0 and count==0,'canonical/cleanup failed')
    text=r.stdout.decode();check(re.search(r'PostgreSQL 18\.\d+',text),'wrong reported engine')
    names=f.parse_cases('canonical',text,f.PIN['cases'])
    f.emit_json('f02-canonical-cases.json',{'unique':names,'repeated_documents':f.PIN['cases']['documents']})
def main(mode):
    check(mode in ('canonical','provider'),'invalid mode')
    root=ROOT/'tools/financial-review/f07'
    check(sha((root/'pins.json').read_bytes())==F07_PINS,'F07 pin file hash mismatch')
    f=load(root/'run.py','f07',F07_RUN)
    guard=load(P(__file__).with_name('key-guard.py'),'key_guard')
    # No shared environment or cloud secrets; reuse reviewed F07 functions with
    # mode-specific absolute deadlines leaving checkout/teardown headroom.
    f.PHASE_SECONDS={'preflight':120,'packages':1250,'canonical':1570,'provider':870,'cleanup':1100}
    with tempfile.TemporaryDirectory(prefix='lmr-f02-') as td:
        work=P(td);home=work/'home';home.mkdir(mode=0o700)
        env={'HOME':str(home),'PATH':'/usr/local/bin:/usr/bin:/bin','LANG':'C.UTF-8','LC_ALL':'C.UTF-8','TMPDIR':str(work),'PYTHONDONTWRITEBYTECODE':'1','CI':'true','NO_COLOR':'1'}
        f.phase('preflight');src=preflight(f,work,mode);f.capacity(work,env)
        if mode=='canonical':
            f.phase('packages');key_and_packages(f,guard,work,env)
            f.phase('canonical');canonical(f,src,env)
        else:
            f.phase('provider');f.provider(work,env)
        check(f.remaining()>0,'phase budget expired')
        f.emit_json('f02-gate-result.json',{'mode':mode,'candidate':CANDIDATE,'carrier':os.environ['GITHUB_SHA'],'run_id':os.environ['GITHUB_RUN_ID'],'result':'PASS','formal_closure':'PENDING'})
        print('F02_EXECUTION_COMPLETE '+mode,flush=True)
if __name__=='__main__':
    try:main(sys.argv[1])
    except Exception as e:
        print('F02_EXECUTION_FAILED '+type(e).__name__+': '+str(e),flush=True);sys.exit(1)
