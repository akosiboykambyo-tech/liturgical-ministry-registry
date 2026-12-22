"""F07 one-time hosted review mechanism. Do not run outside the reviewed Actions job.
All database activity is synthetic and local to the ephemeral runner. No hosted services.
"""
import base64, collections, hashlib, json, os, pathlib, re, shutil, stat, subprocess, sys, tempfile, time, tomllib
P=pathlib.Path
ROOT=P(__file__).resolve().parents[3]
PIN=json.loads(P(__file__).with_name('pins.json').read_text())
CANDIDATE=PIN['candidate']
FIRST='04043aa9fd6f23237d4922360ce98fdd8a32dc95'
PREVIOUS='c6d9192515a8c6e2876bb19a52bae809aa6ed120'
PRIOR_RUNS=('50949426425','50951404911')
PRIOR_RUN=PRIOR_RUNS[-1]
FILES=['.github/workflows/f07-candidate-bound.yml','tools/financial-review/f07/pins.json','tools/financial-review/f07/run.py']
CORRECTIONS=[FILES[0],FILES[2]]
COUNTS={'domain':415,'fs08':97,'fs09':82,'bridge':24,'operations':46,'documents':41,'canonical':44}
MANIFESTS=['postgresql/SHA256SUMS',*['fs09/'+m for m in ['SHA256SUMS','BRIDGE-SHA256SUMS','OPERATIONS-SHA256SUMS','DOCUMENTS-SHA256SUMS','CANONICAL-SHA256SUMS']]]
def require(ok,reason):
    if not ok: raise RuntimeError(reason)
def sha(b): return hashlib.sha256(b).hexdigest()
def blob(b): return hashlib.sha1(b'blob '+str(len(b)).encode()+b'\0'+b).hexdigest()
# Absolute phase deadlines relative to runner entry; leave 260 s before the 60-minute job cap.
PHASE_SECONDS={'preflight':90,'tools':420,'packages':1100,'pg17':1800,'pg18':2500,'provider':3090,'cleanup':3340}
START=None; DEADLINE=None; PHASE=None
def phase(name,now=None):
    global START,DEADLINE,PHASE
    now=time.monotonic() if now is None else now
    if START is None:START=now
    PHASE=name;DEADLINE=START+PHASE_SECONDS[name]
    require(now<DEADLINE,'phase budget expired '+name)
def remaining(now=None):
    return float('inf') if DEADLINE is None else DEADLINE-(time.monotonic() if now is None else now)
def limit_for(requested,buffer=0):
    avail=remaining()-buffer
    require(avail>=1,'phase budget exhausted '+str(PHASE))
    return min(requested,int(avail)) if avail!=float('inf') else requested
def call(args,*,cwd=None,env=None,limit=120,okay=True):
    limit=limit_for(limit)
    r=subprocess.run([str(a) for a in args],cwd=cwd,env=env,stdout=subprocess.PIPE,stderr=subprocess.STDOUT,timeout=limit)
    if okay: require(r.returncode==0,'command failed: '+str(args[0])+' exit '+str(r.returncode))
    return r
def git(*args):return call(['git','-C',ROOT,*args]).stdout
def emit(name,b):
    """Exact bytes framed in public job log; only synthetic test data and safe audit metadata."""
    require(re.fullmatch(r'[A-Za-z0-9_.-]+',name),'invalid evidence name')
    enc=base64.b64encode(b).decode()
    chunks=[enc[i:i+2048] for i in range(0,len(enc),2048)] or ['']
    print(f'F07_BEGIN {name} {len(b)} {sha(b)} {len(chunks)}',flush=True)
    for i,c in enumerate(chunks,1):print(f'F07_DATA {name} {i} {c}',flush=True)
    print(f'F07_END {name}',flush=True)
def emit_json(name,x):emit(name,(json.dumps(x,indent=2,sort_keys=True)+'\n').encode())
def validate_event(e,event,head,parents,diff,workflow_sha,prior_parents,prior_diff,correction_diff,first_parents,first_diff,second_diff):
    require(e.get('GITHUB_ACTIONS')=='true' and e.get('RUNNER_ENVIRONMENT')=='github-hosted' and e.get('RUNNER_OS')=='Linux' and e.get('RUNNER_ARCH')=='X64','standard Linux hosted runner required')
    require(e.get('GITHUB_REPOSITORY')==PIN['repository'] and e.get('GITHUB_REF')=='refs/heads/'+PIN['branch'],'wrong repository/ref')
    require(e.get('GITHUB_EVENT_NAME')=='push' and e.get('GITHUB_RUN_ATTEMPT')=='1','no dispatch or repeat attempts')
    require(event.get('repository',{}).get('full_name')==PIN['repository'] and event['repository'].get('private') is False,'public repository prerequisite failed')
    require(event.get('before')==PREVIOUS and event.get('after')==head==e.get('GITHUB_SHA')==workflow_sha,'wrong trigger or workflow SHA')
    require(parents==[PREVIOUS] and prior_parents==[FIRST] and first_parents==[CANDIDATE],'exact three-carrier ancestry required')
    require(sorted(first_diff)==sorted(['A\t'+f for f in FILES]),'first carrier changed paths mismatch')
    require(sorted(second_diff)==sorted(['M\t'+f for f in CORRECTIONS]),'second carrier changed paths mismatch')
    require(sorted(prior_diff)==sorted(['A\t'+f for f in FILES]),'previous carrier contents mismatch')
    require(sorted(correction_diff)==sorted(['M\t'+f for f in CORRECTIONS]),'not the exact two modified recovery paths')
    require(sorted(diff)==sorted(['A\t'+f for f in FILES]),'not the exact three additive publication paths')
    require(all(event.get(k) is False for k in ('forced','deleted','created')),'not an existing-branch fast-forward push')
    require(re.fullmatch(r'\d+',e.get('GITHUB_RUN_ID','')) is not None and e['GITHUB_RUN_ID'] not in PRIOR_RUNS,'invalid or previous run ID')
def scoped_preflight(work):
    require(os.geteuid()!=0,'runner must be unprivileged')
    e=os.environ
    event=json.loads(P(e['GITHUB_EVENT_PATH']).read_text())
    head=git('rev-parse','HEAD').decode().strip()
    # Checkout depth 4 includes immutable candidate and both failed carriers.
    parents=git('rev-list','--parents','-n','1',head).decode().split()[1:]
    diff=git('diff','--name-status','--no-renames',CANDIDATE,head).decode().splitlines()
    prior_parents=git('rev-list','--parents','-n','1',PREVIOUS).decode().split()[1:]
    prior_diff=git('diff','--name-status','--no-renames',CANDIDATE,PREVIOUS).decode().splitlines()
    correction_diff=git('diff','--name-status','--no-renames',PREVIOUS,head).decode().splitlines()
    first_parents=git('rev-list','--parents','-n','1',FIRST).decode().split()[1:]
    first_diff=git('diff','--name-status','--no-renames',CANDIDATE,FIRST).decode().splitlines()
    second_diff=git('diff','--name-status','--no-renames',FIRST,PREVIOUS).decode().splitlines()
    validate_event(e,event,head,parents,diff,e.get('GITHUB_WORKFLOW_SHA'),prior_parents,prior_diff,correction_diff,first_parents,first_diff,second_diff)
    for path in FILES:
        entry=git('ls-tree',head,'--',path).decode().strip()
        require(entry.startswith('100644 blob '),'expected regular file '+path)
    require(git('show',PREVIOUS+':'+FILES[1])==git('show',head+':'+FILES[1]),'pins changed')
    vc=git('show',CANDIDATE+':vercel.json')
    require(blob(vc)==PIN['vercel_blob'] and vc==git('show',head+':vercel.json'),'Vercel blob changed')
    require(json.loads(vc)['git']['deploymentEnabled']=={PIN['branch']:False,'chore/agency-studio-integration':False},'exclusion mismatch')
    for path,want in PIN['f02_blobs'].items():
        require(blob(git('show',CANDIDATE+':'+path))==want,'F02 workflow pin mismatch')
    src=work/'src';src.mkdir()
    require(len(PIN['blobs'])==179,'179 pins required')
    for name,want in PIN['blobs'].items():
        p=P(name); require(not p.is_absolute() and '..' not in p.parts,'unsafe path')
        b=git('cat-file','blob',CANDIDATE+':tools/financial-review/'+name)
        require(blob(b)==want,'candidate blob mismatch '+name)
        target=src/p;target.parent.mkdir(parents=True,exist_ok=True);target.write_bytes(b)
    require({s:len(n) for s,n in PIN['cases'].items()}==COUNTS,'case inventory changed')
    manifest_count=0
    for m in MANIFESTS:
        p=src/m
        for l in p.read_text().splitlines():
            h,n=l.split(maxsplit=1);rel=P(n)
            require(not rel.is_absolute() and '..' not in rel.parts,'manifest path')
            require(sha((p.parent/rel).read_bytes())==h,'manifest mismatch '+m+' '+n);manifest_count+=1
    require(manifest_count==40,'manifest inventory changed')
    pr={'candidate_sha':CANDIDATE,'trigger_sha':head,'workflow_sha':e['GITHUB_WORKFLOW_SHA'],'run_id':e['GITHUB_RUN_ID'],'run_attempt':e['GITHUB_RUN_ATTEMPT'],'repository':e['GITHUB_REPOSITORY'],'ref':e['GITHUB_REF'],'runner_environment':e['RUNNER_ENVIRONMENT'],'runner_os':e['RUNNER_OS'],'runner_arch':e['RUNNER_ARCH'],'runner_image':e.get('ImageOS'),'runner_image_version':e.get('ImageVersion'),'changed_paths':diff,'previous_carrier_sha':PREVIOUS,'previous_failed_run_id':PRIOR_RUN,'prior_failed_run_ids':list(PRIOR_RUNS),'first_carrier_sha':FIRST,'correction_paths':correction_diff,'verified_blobs':179,'verified_manifest_entries':manifest_count,'source_manifest_sha256':sha(P(__file__).with_name('pins.json').read_bytes())}
    emit_json('provenance.json',pr);return src
def download(url,path,limit=120,env=None):
    call(['curl','--fail','--silent','--show-error','--location','--proto','=https','--proto-redir','=https','--max-time',str(limit),url,'-o',path],limit=limit+10,env=env)
def provision_tools(work,env):
    node=work/'node.tar.xz'; ts=work/'ts.tgz'
    download(PIN['node']['url'],node,env=env)
    require(sha(node.read_bytes())==PIN['node']['sha256'],'Node archive digest')
    download(PIN['typescript']['url'],ts,env=env)
    require('sha512-'+base64.b64encode(hashlib.sha512(ts.read_bytes()).digest()).decode()==PIN['typescript']['integrity'],'TypeScript archive integrity')
    (work/'node').mkdir();(work/'ts').mkdir()
    call(['tar','-xJf',node,'--strip-components=1','-C',work/'node'])
    call(['tar','-xzf',ts,'--strip-components=1','-C',work/'ts'])
    env['PATH']=str(work/'node/bin')+':'+str(work/'ts/bin')+':'+env['PATH']
    # npm install/lifecycle scripts are unnecessary; executable bit from official tarball.
    require(call(['node','--version'],env=env).stdout.decode().strip()=='v'+PIN['node']['version'],'Node version')
    require(call(['tsc','--version'],env=env).stdout.decode().strip()=='Version '+PIN['typescript']['version'],'TypeScript version')
    return {'node':PIN['node']['version'],'typescript':PIN['typescript']['version'],'node_sha256':PIN['node']['sha256'],'typescript_integrity':PIN['typescript']['integrity']}
def key_fingerprint(data):
    records=[line.split(':') for line in data.decode().splitlines()]
    prim=[]; pending=False
    for row in records:
        if row[0]=='pub':
            require(not pending,'pub without fingerprint')
            require(len(row)>6 and row[1] not in ('r','e','d','i') and (not row[6] or row[6].isdigit() and int(row[6])>time.time()),'invalid, revoked, expired or disabled primary key')
            pending=True
        elif row[0]=='fpr' and pending:
            require(len(row)>9,'invalid key fingerprint');prim.append(row[9]);pending=False
    require(not pending and len(prim)==1,'exactly one primary key required')
    return prim[0]
UBUNTU_ARMOR_SHA256='2a3cc57ab6b47626b496a101c29af6dfe54d54d03d613f2326b9f2a30a15c39b'
UBUNTU_FINGERPRINT='F6ECB3762474EDA9D21B7022871920D1991BC93C'
UBUNTU_ARMOR_B64=(
    'LS0tLS1CRUdJTiBQR1AgUFVCTElDIEtFWSBCTE9DSy0tLS0tCgptUUlOQkZ1Zndkb0JFQUR2L0d4eXR4L0xjU1hZdU0wTXdLb2pi'
    'QnllODFzMEcxbkV4K2x6NlZBVXBJVVpuYmtxCmRYQkhDK2R3ckdTL0NlZUx1QWpQUkxVOEFveEUvamp2WlZwOHhGR0VXSFlka2xx'
    'WEdaL2dKZlA1ZDNmSVVCdFoKSFpFSmw4QjhtOXBNSGYvQVFRZHNDK1l6aXpTRzV0NU1obm90dzA0NExYdGRFRWt4MnQ2SnowT0dy'
    'aCs1SW94cQpYN3BaaXE2Q3YxOUJvaGFVaW9LTWRwN0VTNlJZZk43b2w2SFNMRmxyTVh0VmZoL2lqcE45ajNaaFZHVmVSQzhrCktI'
    'UXNKNVBrSWJtdnhCaVVoN1NKbWZaVXgwSVFoTk1hREhYZmRaQUdOdG5oenpOUmViMUZxTkxTVmtyUy9QbnMKQVF6TWhHMUJEbTJW'
    'T1NGNjRqZWJLWGZmRnFNNUxYUlFUZXFUTHNqVWJicnFSNnMvR0NPOFVGN2pmVWo2STd0YQpMeWdtc0hPL0pENGpwS1JDMGdicFVC'
    'ZmFpSnlMdnVlcHgza1dvcUwzc04wTGhsTUk4MCtmQTdHVHZvT3g0dHBxClZsemxFNlRhall1K2pmVzNRcE9GUzVld0VNZEwyNmh6'
    'eHNaZy9nZVp2VGJBcmNQK09zSktSbWh2NGtObzZBeWQKeUhRLzNaVi9mM1g5bVQzL1NQTGJKYXVta2dwM1l6ZDZ0NVBlQnUrWlFr'
    'L21ONVdOTnVhaWhORVY3bGxiMVpodgpZMEZ4dTlCVmQvQk5sMHJ6dXhwM3JJaW5CMlRYMlNDZzd3RTV4WGt3WHVRLzJlVERFMHYw'
    'SGxHbnRrdVpqR293CkRaa3hIWlFTeFpWT3pkWkNSVmFYL1dFRkxwS2EyQVFwdzVSSnJRNG9aL09maWZYeUp6UDI3bzAzd1FBUkFR'
    'QUIKdEVKVlluVnVkSFVnUVhKamFHbDJaU0JCZFhSdmJXRjBhV01nVTJsbmJtbHVaeUJMWlhrZ0tESXdNVGdwSUR4bQpkSEJ0WVhO'
    'MFpYSkFkV0oxYm5SMUxtTnZiVDZKQWpnRUV3RUtBQ0lGQWx1Zndkb0NHd01HQ3drSUJ3TUNCaFVJCkFna0tDd1FXQWdNQkFoNEJB'
    'aGVBQUFvSkVJY1pJTkdaRzhrOExITVFBS1MyY254ei81V2FvQ09XQXJmNWc2VUgKYmVPQ2djNURCbTBoQ3VGRFpXV3Y0MjdhR2Vp'
    'M0NQdUx3MERHTENYWmR5YzVkcUU4bXZqTWxPbW1BS0tsajF1RwpnM1RZQ2JRV2pXUGVNbkJQWmJrRmdrWm9YSjcvNkNCN2JXUmh0'
    'MXNIenB0MUxUWitTWUR3T3dKNjhRUnA3RFJhClpsOVk2UWlVYmV1aHEyRFVjVG9mVmJCeGJocmNrTjRadGVMdm0rL25HOW0vY2lv'
    'cGM2Nkx3UmRreHFmSjMyQ3kKcSsxVFM1VmFJSkRHN0RXemlHK0tidTZxQ0RNNFFObGczTEg3cDE0Q3JSeEFiYzRsdm9oUmdzVjRl'
    'UXFzSWNkRgprdVZZNUhQUGoySzhUcXBZNlNUZThHaDBhcHJHMVJWOFpLYXkzS1NNcG55VjFmQUtuNGZNOWJ5aUx6UUFvdkMwCkxa'
    'OU1NTXNyQVMvNDVBdkMzSUVLU1NoakxGbjFYMWRSQ2lPNi83am1aRW9adEFwNTNoa2Y4U01Cc2k3OGhWTnIKQnVtWndmSWRCQTF2'
    'MjIrTFk0eFFLOHE0WENvUmNBOUcrcHZ6VTlZVlc3Y1JuRFpaR2wwdXdPdzd6OVBrUUJGNQpLRktqV0R6NGZDaytLNitZdEdwb3ZH'
    'S2VrR0JiOEk3RUE2VXB2UGdxQS9RZEkwdDFJQlAwTjA2UlFjczFmVWFBClFFdHo2REd5NXprUmhSNHBHU1puK2RGRVQ3UGRBakVL'
    'ODR5N0JkWTR0K1UxamNTSXZCajBGMkI3THdSTDd4R3AKU3BJS2kvZWtBWExzMTE3YnZGSGFDdm1VWU43SlZwMUdNbVZGeGhJZHg2'
    'Q0ZtM2Z4RzhRak5iNXRlcmUvWXFLKwp1T2djWG55MVVsd3RDVXpsclNhUAo9OUFkTQotLS0tLUVORCBQR1AgUFVCTElDIEtFWSBC'
    'TE9DSy0tLS0tCg=='
)
PGDG_ARMOR_SHA256='0144068502a1eddd2a0280ede10ef607d1ec592ce819940991203941564e8e76'
PGDG_FINGERPRINT='B97B0AFCAA1A47F044F244A07FCC7D46ACCC4CF8'
PGDG_ARMOR_B64=(
    'LS0tLS1CRUdJTiBQR1AgUFVCTElDIEtFWSBCTE9DSy0tLS0tCgptUUlOQkU2WFI4SUJFQUNWZERLVDJIRUgxSXlIelhrYjRuSVdB'
    'WTdlY2hqUnhvN01UY2o0dmJYQXlCS09mamphClVyQkVKV0hONmZqS0pYT1lXWEhMSVlnMGhPR2VXOXFjU2lhYTEvcllJYk96amZH'
    'ZmhFNHgwWStOSkhTMWRiMFYKRzZHVWozcVhhZXlxSUpHUzJ6N20wVGh5NExnci9McFpsWjc4TmYxZmxpU3pCbE1vMXNWN1BwUC83'
    'elVPK2FBNApiS2E4UmlvM3dlTVhRT1pnY2x6Z2VTZHF0d0tueUtUUWRYWTVNa0gxUVh5RklrMW5UZld3eXFwSmpIbGd0d01pCmMy'
    'Y3hqcUc1bm5WOXJJWWxUVGpZRzZSQmdscTBTbXpGL3JhQm5GNEx3anhxNHFScXZSbGxCWGRGdTUrMnBNZkMKSVoxMEhQUmRxRENU'
    'TjYwRFVpeCtCVHpCVVQzME56YUxoWmJPTVQ1UnZRdHZUVmdXcGVJbjIwaTJOclBXTkNVaApoajQ5MGRLRExwSy92K0E1L2k4elB2'
    'TjRjNk1rREhpMUZaZmFvejM4NjNkeWxVQlIzSXAyNm9NMGhIWGY0LzJVCkEvb0E0cENsMlcwaGM0YU50b3pqS0hrVmpSeDVROC9o'
    'Vll1KzM5Y3NGV3hvNllTQi9LZ0lFdyswVzhEaVRJSTMKUlFqL09sRDY4WkRtR0x5UVBpSnZhRXRZOWZEcmNTcEkwRXNtMGk0c2pr'
    'TmJ1dWgwQ3Z3d3dxbzVFRjF6ZmtWagpUcXoyUkVZUUdNSkdjNUxVYklwazVzTUhvMUhXVjAzOFRXeGxEUnd0T2R6dzA4elFBNkJl'
    'V2U5Rk9va1JQZVIyCkFxaHlhSkp3T1pKb2RLWjc2UytMRHdGa1RMekVLbllQQ3prb1J3THJFZE50MU03d1FCVGhuQzV6NndBUkFR'
    'QUIKdEJ4UWIzTjBaM0psVTFGTUlFUmxZbWxoYmlCU1pYQnZjMmwwYjNKNWlRSk9CQk1CQ0FBNEFoc0RCUXNKQ0FjRApCUlVLQ1Fn'
    'TEJSWUNBd0VBQWg0QkFoZUFGaUVFdVhzSy9Lb2FSL0JFOGtTZ2Y4eDlScXpNVFBnRkFsaHRDRDhBCkNna1FmOHg5UnF6TVRQZ0VD'
    'eEFBazh1TCtkd3ZlVHY2ZUgyMXRJSGNsdHQ4VTNPZmFqZG8rRC9heU81M0xpWU8KeGkyN2tkSEQwenZGTVVXWExHeFF0V3llcXFE'
    'UnZEYWdmV2dsSHVjSWNhTHhveE53TDgrZSs5aFZGSUVza1FBWQprVlRvQkNLTVhUUURMYXJ6OC9KMDMwUG1jdjNpaGJ3QitqaG55'
    'a011eXlObWh0NGtxMENOZ25sY01DZFZ6MGQzCnovMDlwdXJ5SUhKckQrQTh5M1RENFJNNzRzblF1d2M5dTVic2NrdlJ0UkpLYlAz'
    'R1g1SmFGWkFxVXlaTlJKUkoKVG4yT1FSQmhDcHhobFoyYWZrQVBGSXEyYVZuRXQvSWU2dG1lUkN6c1czbE94RUgySzdNUVNmU3Uv'
    'a1J6N0VMZgpDejNOSkhqN3JNekMrNzZSaHNhczYwdDlDam12TXVHT05FcGN0aWpEV09OTEN1Y2gzUGRqNlhwQytNVnhwZ0J5CjJW'
    'VWRrdW5iNDhZaFhOVzBqZ0ZHTS9CRlJqK2RNUU9VYlk4UGpKanNtVlYwam9EcnVXQVRRRy9NNEM3TzhpVTAKQjdvNnlWdjRtOExE'
    'RU45Q2lSNnI3SDE3bTR4WnNlVDNmKzBRcE1lN2lRano2WHhUVUZSUXhYcXptTm5sb0ExVAo3Vmp3UHFJSXprai91MFY4bklDRy9r'
    'dEx6cDFPc0NGYXRXWGg3TGJVK2h3WWw2Z3NGSC9tRkRxVnhKMytES1FpCnZ5ZjFOYXR6RXdsNjJmb1ZqR1VTcHZoM3ltdG10VVE0'
    'SlVrTkRzWGlSQldjemFpR1N1ekQ5UWkwT05ka0FYM2IKZXdxbU40VGZFK1hJcENQeHhIWHdHcTlSdjFJRmpPZENYMGlHNDM2R0h5'
    'VExDMXRUVUlLRjV4VjRZMCtjWElPSQpSZ1FRRVFnQUJnVUNUcGRJN2dBS0NSREZyM2RLV0ZFTFdxYVBBS0QxVHRUNWMzc1p6OTJG'
    'ajk3S1ltcWJOUVpQCitBQ2ZTQzYraGZ2bGo0R3htVWpwMWFlcG9WVG8zd2VKQWh3RUVBRUlBQVlGQWs2WFNRc0FDZ2tRVEZwcnF4'
    'TFMKcDY0RjhRLy9jQ2N1dHdySDUwVW9SRmVqZzBFSVphdjZMVUtlakM2a3BMZXViYkV0dWFJSDNyMnpNYmxQR2M0aQorZU1RS28v'
    'UHF5UXJjZVJYZU5ObHFPNi9leEhvellpMm1ldWR4YTZJdWRod0pJT24xTVF5a0piTk1TQzJzR1VwCjFXNU0xTjVFWWd0NGh5K3Fo'
    'bGZuRDY2TFI0Rys5dDVGc2NUSlN5ODRTZGlPdXFnQ09wUW1Qa1ZSbTFIWDVYMSsKZG1uek1PQ2s1TEhIUXVpYWNWMHFlR083SmNC'
    'Q1ZFSURyK3VoVTFIMnU1R1BGTkhtNXUxNW4yNXRPeFZpdmI5NAp4ZzZORGpvdUVDQkg3Y0NWdVc3OVljRXhILzBYMy85RzQ1cmpk'
    'SGxLUEgxT0lVSmlpWDQ3T1R4ZEczZEFiQjRRCmZuVmlSSmhqZWhGc2NGdllXU3FYbzNwZ1dxVXNFdnY5cUphYzJaRU1Tejl4Mm1q'
    'MGVrV3h1TTYvaEdXeEpkQisKKzk4NXJJZWxQbWM3VlJBWE9qSXhXa25yWG5QQ1pBTWxQbERMdTYrdlo1QmhGWDBCZTN5MzhmN0dO'
    'Q3hGa0p6bApoV1o0Q2ozV29qTWorMERhQzFlS1RqM3JKN09KbHQ5Uzl4bk83T09QRVVUR3l6Z05JREF5Q2l1OEY0aHVMUGFUCmFw'
    'ZTZSdXB4T01IWmVvQ1ZscXgzb3VXY3RlbEIyb05YY3h4aVEvOHkrMjFhSGZENG4vQ2lJRndEdklRamw3ZGcKbVQzdTVMcjZ5eHVv'
    'c1IzUUp4MVA2clA1WnJEVFA5a2hUMzB0K0haQ2J2czVQcSt2LzltNlhEbWkrTmxVN1p1aApFaHk5N3RMM3VCRGdvTDRiLzVCcEZM'
    'NVU5bnJ1UGxRekdxMVA5amo0MGR4QWFEQVgvV0tKQWowRUV3RUlBQ2NDCkd3TUZDd2tJQndNRkZRb0pDQXNGRmdJREFRQUNIZ0VD'
    'RjRBRkFsQjVLeXdGQ1FQREZ0OEFDZ2tRZjh4OVJxek0KVFBodUNRLy9RQWpSU0FPQ1EwMnFtVUFpa1QrbVRCNmJhT0Fha2tZcTZ1'
    'SGJFTzdxUFprdjRFL00rSFBJSjR3ZApuQk5lU1FqZnZkTmNaQkEveDBocjVFTWNCbmVLS1BEajRoSjBwYW5PSVJRbU5TVFRoUXc5'
    'T1UzNTFnbTNZUWN0CkFNUFJVdTFmVEpBTC9BdVpVUWY5RVNtaHlWdFdObEgvNTZIQmZZakU0aVZlYVJra05MSnlYM3ZrV2RKU013'
    'Qy8KTE8zTHcvME0zUjhpdERzbTc0Rjh3NHhPZFNRNTJuU1JGUmg3UHVuRnRSRWwrUXpRM0VBL1dCNEFJajNWb2hJRwprV0RmUEZD'
    'elYzY3laUWlFbmpBZTlnRzVwSHNYSFVXUXNERloxMnQ3ODRKZ2tHeU81d1QyNnB6VGl1QXBXTTNrCi85VitvM0hKU2dINWhuN3d1'
    'VGkzVGVsRUZ3UDFmTnpJNWlVVXRaZHR4YkZPZldNblpBeXBFaGFMbVhOa2c0ekQKa0g0NHIwc3M5ZlIwREFnVWF2MWEyNVVuYk9u'
    'NFBnSUVReTJmZ0hLSHdScEN5MjBkNm9DU2xtZ3lXc1I0MEVQUApZdnRHcTQ5QTJhSzZpYlhtZHZ2RlQrVHM4WitxMlNrRnBvWUZY'
    'MjBtUjJuc0YwZmJ0MWxmSDY1UDY0ZHVreGVSCkd0ZVdJZU5ha0RENDBiQUFPSDgrT2FvVEdWQkoyQUNKZkxWTk01M1BFb2Z0YXZB'
    'd1VZTXJSOTEwcXZ3WWZkLzQKNnJoNDZnMUZycjlTRk1LWUU5dXZJSklnRHNRQjNRQnA3MWhvdVU0SDU1TTVHRDhYVVJZcytiZmlR'
    'cEpHMXA3ZQpCOGU1alp4MVNhZ05XYzRYd0wyRnpROXN2cmtiZzFZKzM1OWJ1VWlQN1Q2UVhYMnpZKytKQWowRUV3RUlBQ2NDCkd3'
    'TUZDd2tJQndNRkZRb0pDQXNGRmdJREFRQUNIZ0VDRjRBRkFsRXFiWlVGQ1FnMndFRUFDZ2tRZjh4OVJxek0KVFBoRk1RLy9XeEFm'
    'S01kcFNJQTlvSUMveVBEL2RKcFkvK0R5b3VPbGpwRTZNdWNNeS9BckJFQ2pGVEJ3aS9qOQpOWU00eW5BazM0SWtodU5leGMxaTkv'
    'MDVmNVJNNityaUxDTGdBT3NBRERiSEQ0bWlaem9TeGlWcjZHUTNZWE1iCk9HbGQ5a1Y5U3k2bUdOamNVb3Y3aUZjZjVIeTV3M0Fq'
    'UGZLdVI5elhzd3lmeklVMVlYT2JpaVpUMzhsNTVwcC8KQlNndkdWUXN2Yk5qc2ZmNUNiRUtYUzdxM3hXK1d6TjBRV0Y2WXNmTlZo'
    'RmpSR2o4aEt0SHZ3S2NBMDJ3d2pMZQpMWFZUbTY5MTVaVUtoWlhVRmMwdk00UGo0RWdOc3dIOE9qdzlBSmFLV0pJWm1MeVcrYVAr'
    'd3B1Nll3VkNpY3hCClk1OUN6Qk8ycFBKRGZLRlF6VXRyRXJrOWlyWGV1Q0NMZXNEeWlyeEpodjhvMEpBdm1uTUFLT0xoTkZVclNR'
    'Mm0KKzNFbkY3emhmejcwZ0hXK0VHOFg4bUwvRU4zL2RVTTA5ajZUVnJqdHc0M1JMeEJ6d01EZWFyaUZGOXlDKzViTAp0bkdneGpz'
    'QjlJazZHVjV2MzQvTkVFR2YxcUJpQXpGbURWRlJabHJORGtxNmdtcHZHbkE1aFVXTnIreTBpMDFMCmpHeWFMU1dIWWpndzJVRVFP'
    'cWNVdFRGSzlNTnpiWnplNG1WYUhNRXo5L2FNZlgyNVI2cWJpTnFDQ2h2ZUltOG0KWXI1RHMyemRaeCtHNWJBS2R6WDdueDJJVUF4'
    'RlFKRUU5NFZMU3AzbnBBYVRXdjNzSHI3ZFI4dFN5VUo5cG9EdwpndzRXOUJJY25BTTd6dkZZYkxGNUZOZ2dnLzI2bmpIQ0NONzBz'
    'SHQ4ekd4S1FJTk1jNlNKQWowRUV3RUlBQ2NDCkd3TUZDd2tJQndNRkZRb0pDQXNGRmdJREFRQUNIZ0VDRjRBRkFsTHBGUmtGQ1E2'
    'RUp5MEFDZ2tRZjh4OVJxek0KVFBqT1pBLy9acDBlMjVwY3ZsZTdjTGMwWXVGcjlwQnYySklrTHpQbTgzbmtjd0tteGFXYXlVSUc0'
    'U3Y2cEg2aAptOCtTL0NIUWlqL3lGQ1grbzNuZ013Mko5SEJVdmFmWjRibmJJMFJHSjcwR3NBd3JhUTBWbGtJZmc3R1V3M1R6CnZv'
    'R1lPNDJyWlRydTlTMEsvNm5GUDZEMUhVdStVK0FzSk9OTGViNm95cFFnSW5mWFFFeFBaeWxpVW5IZGlwZWkKNFdSMVlGVzZzalNr'
    'WlQvNUMzSjF3a0F2UGw1bHZPVnRoSTlaczZiWmxKTFp3dXNLeFUwVU00QnRndTFTZjNubgpKY0htemlzaXh3UzlQTUhFK0FnUFdJ'
    'R1NlYy9OMjdhMEttVFR2SW1WNks2bkVqWEpleTBLMitFWUp1SUJzWVVOCm9yT0dCd0RGSWhmUms5cUdscGd0MEtSeWd1VitBUDVx'
    'dmdyeTk1SXJZdHJPdUU3MzA3U2lkRWJTbnZPNWV6TmUKbUU3Z1Q5WjF0TTdJTVBmbW9LcGg0QmZwTm9IN2FYaVFoMVdvK0NoZFA5'
    'MmhaVXRRclkyTm0xM2Nta3hZalE0WgpnTVdmWU1DK0RBL0dvb1NnWk01aTZoWXF5eWZBdVVEOWt3Uk42QnFUYnVBVUFwK2hDV1ll'
    'TjREODhzTFlwRmgzCnBhRFlOS0orR2Y3WXlpNmdUaGNWOTU2UlVGREgzeXM1RGswdkRMOU5pV3dkZWJXZlJGYnpvUk0zZHlHUDg4'
    'OWEKT3lMelMzbWg2bkh6WnJOR2hXNzNrc2xTUWVrOHRqS3JCKzU2aFhPbmI0SGFFbFRaR0R2RDV3bXJyaE45NGtieQpHdHozY3lk'
    'SW9odk5POWQ5MCsyOWgwZUdFRFl0aTdqN21hSGtCS1VBd2xjUHZNZzVtM1k9Cj1EQTFUCi0tLS0tRU5EIFBHUCBQVUJMSUMgS0VZ'
    'IEJMT0NLLS0tLS0K'
)
UBUNTU_HOST_KEYRING=P('/usr/share/keyrings/ubuntu-archive-keyring.gpg')
UBUNTU_ARCHIVE='https://archive.ubuntu.com/ubuntu'
UBUNTU_SECURITY='https://security.ubuntu.com/ubuntu'
PGDG_ARCHIVE='https://apt.postgresql.org/pub/repos/apt'
def verify_platform(release,arch):
    fields={}
    for line in release.splitlines():
        if '=' in line and not line.startswith('#'):
            k,v=line.split('=',1);fields[k]=v.strip('"')
    require(fields.get('ID')=='ubuntu' and fields.get('VERSION_ID')=='24.04' and fields.get('VERSION_CODENAME')=='noble' and arch=='amd64','requires Ubuntu 24.04 noble amd64')
def apt_sources(ubuntu_key,pgdg_key):
    # No inherited mirror/source discovery. Exact official suites and explicit keyring per repository.
    return (
        f'deb [arch=amd64 signed-by={ubuntu_key}] {UBUNTU_ARCHIVE} noble main restricted universe multiverse\n'
        f'deb [arch=amd64 signed-by={ubuntu_key}] {UBUNTU_ARCHIVE} noble-updates main restricted universe multiverse\n'
        f'deb [arch=amd64 signed-by={ubuntu_key}] {UBUNTU_SECURITY} noble-security main restricted universe multiverse\n'
        f'deb [arch=amd64 signed-by={pgdg_key}] {PGDG_ARCHIVE} noble-pgdg main\n'
    )
def apt_options(source,lists,empty):
    return ['-o','Dir::Etc::sourcelist='+str(source),'-o','Dir::Etc::sourceparts='+str(empty),
            '-o','Dir::State::lists='+str(lists),'-o','Dir::Cache::pkgcache=','-o','Dir::Cache::srcpkgcache=',
            '-o','Dir::Etc::trusted=/dev/null','-o','Dir::Etc::preferences=/dev/null','-o','Dir::Etc::preferencesparts='+str(empty),
            '-o','Dir::Etc::trustedparts='+str(empty),
            '-o','APT::Get::AllowUnauthenticated=false','-o','Acquire::AllowInsecureRepositories=false',
            '-o','Acquire::AllowDowngradeToInsecureRepositories=false','-o','Acquire::Check-Valid-Until=true',
            '-o','Acquire::Check-Date=true','-o','APT::Update::Error-Mode=any','-o','Acquire::Retries=0',
            '-o','Acquire::https::AllowRedirect=false','-o','Acquire::https::Verify-Peer=true','-o','Acquire::https::Verify-Host=true']
def selected_pgdg_version(info,package):
    match=re.search(r'^\s*Candidate:\s*(\S+)\s*$',info,re.M)
    require(match is not None and 'pgdg' in match.group(1),'expected PGDG candidate package '+package)
    version=match.group(1); in_candidate=False; found=False
    for line in info.splitlines():
        v=re.match(r'^\s*(?:\*\*\*\s+)?(\S+)\s+(\d+)\s*$',line)
        if v: in_candidate=v.group(1)==version
        elif in_candidate and re.match(r'^\s*\d+\s+'+re.escape(PGDG_ARCHIVE)+r'/?\s+noble-pgdg/main\s+amd64\s+Packages\s*$',line):
            found=True
    require(found,'selected version not supplied by expected PGDG origin '+package)
    return version
def protected_path(path,kind,owner=0):
    # Check each ancestor without following symlinks; allow only trusted ownership and modes.
    require(path.is_absolute() and '..' not in path.parts,'unsafe trust path')
    for current in [*reversed(path.parents),path]:
        st=current.lstat()
        require(st.st_uid==owner and st.st_mode&0o022==0,'writable or non-owned trust path '+str(current))
        expected=stat.S_ISREG if current==path and kind=='file' else stat.S_ISDIR
        require(expected(st.st_mode),'symlink or wrong trust path type '+str(current))
def host_key_metadata(path):
    # Diagnostic only. No host key bytes are imported or trusted.
    try:
        st=path.lstat()
        return {'path':str(path),'realpath':str(path.resolve()),'mode':oct(stat.S_IMODE(st.st_mode)),'uid':st.st_uid,'symlink':stat.S_ISLNK(st.st_mode)}
    except OSError as e:return {'path':str(path),'error':type(e).__name__}
def verified_key(work,label,encoded,digest,fingerprint,env):
    raw=base64.b64decode(encoded,validate=True)
    require(sha(raw)==digest,'public key armor digest mismatch '+label)
    armor=work/(label+'.asc');armor.write_bytes(raw)
    ghome=work/(label+'-gnupg');ghome.mkdir(mode=0o700)
    args=['/usr/bin/gpg','--no-options','--batch','--homedir',ghome]
    r=call([*args,'--with-colons','--show-keys',armor],env=env)
    require(key_fingerprint(r.stdout)==fingerprint,'public key fingerprint mismatch '+label)
    binary=work/(label+'.gpg')
    call([*args,'--dearmor','--output',binary,armor],env=env)
    r=call([*args,'--with-colons','--show-keys',binary],env=env)
    require(key_fingerprint(r.stdout)==fingerprint,'binary public key fingerprint mismatch '+label)
    return binary
def apt_configuration(empty):
    # APT_CONFIG is read before standard fragments; disable inherited apt.conf and apt.conf.d.
    return f'Dir::Etc::Parts "{empty}";\nDir::Etc::main "/dev/null";\n'
def verify_release(lists,ubuntu_key,pgdg_key,env):
    expected={'archive.ubuntu.com_ubuntu_dists_noble_InRelease':(ubuntu_key,UBUNTU_FINGERPRINT),
              'archive.ubuntu.com_ubuntu_dists_noble-updates_InRelease':(ubuntu_key,UBUNTU_FINGERPRINT),
              'security.ubuntu.com_ubuntu_dists_noble-security_InRelease':(ubuntu_key,UBUNTU_FINGERPRINT),
              'apt.postgresql.org_pub_repos_apt_dists_noble-pgdg_InRelease':(pgdg_key,PGDG_FINGERPRINT)}
    # APT update must succeed strictly; require all four signed index files as independent evidence.
    observed={p.name for p in lists.iterdir() if p.name.endswith('_InRelease')}
    require(observed==set(expected),'signed InRelease inventory mismatch')
    results={}
    for name,(key,fpr) in expected.items():
        path=lists/name;protected_path(path,'file')
        r=call(['/usr/bin/gpgv','--homedir',env['HOME'],'--status-fd','1','--keyring',key,path],env=env,okay=False)
        require(r.returncode==0,'InRelease signature verification failed '+name)
        verify_signature_status(r.stdout,fpr)
        results[name]={'sha256':sha(path.read_bytes()),'signer':fpr}
    emit_json('signed-release-verification.json',results)
def verify_signature_status(data,fingerprint):
    lines=data.decode().splitlines()
    require(not any(re.match(r'^\[GNUPG:\] (BADSIG|ERRSIG|NO_PUBKEY|EXPKEYSIG|EXPSIG|REVKEYSIG|KEYEXPIRED|SIGEXPIRED|KEYREVOKED)( |$)',l) for l in lines),'rejected release signature status')
    valid=[l.split()[2:] for l in lines if l.startswith('[GNUPG:] VALIDSIG ')]
    require(len(valid)==1 and valid[0][0]==fingerprint,'unexpected release signer')
def docker_space(env):
    root=P(call(['docker','info','--format','{{.DockerRootDir}}'],env=env).stdout.decode().strip())
    require(root.is_absolute() and root.is_dir(),'unknown Docker storage root')
    return shutil.disk_usage(root).free
def capacity(work,env,min_gib=8):
    free=shutil.disk_usage(work).free
    docker_free=docker_space(env)
    inv=inventory(env)
    emit_json('capacity.json',{'workspace_free_bytes':free,'docker_free_bytes':docker_free,'docker':inv,'phase_seconds':PHASE_SECONDS,'host_key_metadata':host_key_metadata(UBUNTU_HOST_KEYRING)})
    require(min(free,docker_free)>=min_gib*1024**3 and not inv['containers'],'insufficient disk or nonempty runner Docker')
def provision_pg(work,env):
    verify_platform(P('/etc/os-release').read_text(),call(['/usr/bin/dpkg','--print-architecture'],env=env).stdout.decode().strip())
    require(PGDG_FINGERPRINT==PIN['pgdg']['fingerprint'],'PGDG pin mismatch')
    ub=verified_key(work,'ubuntu',UBUNTU_ARMOR_B64,UBUNTU_ARMOR_SHA256,UBUNTU_FINGERPRINT,env)
    pg=verified_key(work,'pgdg',PGDG_ARMOR_B64,PGDG_ARMOR_SHA256,PGDG_FINGERPRINT,env)
    run=os.environ['GITHUB_RUN_ID'];require(re.fullmatch(r'\d+',run) is not None,'invalid run ID')
    source_dir=P('/etc/apt/f07-isolated-'+run);lists=P('/var/lib/apt/f07-lists-'+run)
    for d in (source_dir,lists):
        protected_path(d.parent,'dir')
        require(not os.path.lexists(d),'unexpected apt isolation directory')
        call(['sudo','/usr/bin/install','-d','-o','root','-g','root','-m','0755',d],env=env)
        protected_path(d,'dir')
    empty=source_dir/'empty';source=source_dir/'sources.list';config=source_dir/'apt.conf'
    call(['sudo','/usr/bin/install','-d','-o','root','-g','root','-m','0755',empty],env=env);protected_path(empty,'dir')
    ubuntu_key=source_dir/'ubuntu.gpg';pgdg_key=source_dir/'pgdg.gpg'
    listfile=work/'f07-sources.list';listfile.write_text(apt_sources(ubuntu_key,pgdg_key))
    cfgfile=work/'f07-apt.conf';cfgfile.write_text(apt_configuration(empty))
    for src,dest in ((ub,ubuntu_key),(pg,pgdg_key),(listfile,source),(cfgfile,config)):
        require(not os.path.lexists(dest),'unexpected trust file')
        call(['sudo','/usr/bin/install','-o','root','-g','root','-m','0644',src,dest],env=env)
        protected_path(dest,'file');require(sha(dest.read_bytes())==sha(src.read_bytes()),'installed trust/config byte mismatch')
    opts=apt_options(source,lists,empty)
    aenv=env|{'APT_CONFIG':str(config)}
    rootapt=['sudo','/usr/bin/env','-i','PATH=/usr/bin:/bin','LANG=C.UTF-8','LC_ALL=C.UTF-8','DEBIAN_FRONTEND=noninteractive','APT_CONFIG='+str(config),'/usr/bin/apt-get']
    # Sandbox config must be the effective config, including source parts, trust and signature checks.
    conf=call(['/usr/bin/apt-config',*opts,'dump'],env=aenv).stdout.decode()
    verify_apt_config(conf,empty,source,lists)
    emit_json('apt-source-plan.json',{'ubuntu_fingerprint':UBUNTU_FINGERPRINT,'ubuntu_armor_sha256':UBUNTU_ARMOR_SHA256,'ubuntu_keyring_sha256':sha(ubuntu_key.read_bytes()),
        'pgdg_fingerprint':PGDG_FINGERPRINT,'pgdg_armor_sha256':PGDG_ARMOR_SHA256,'pgdg_keyring_sha256':sha(pgdg_key.read_bytes()),
        'sources':listfile.read_text(),'options':opts,'platform':'ubuntu 24.04 noble amd64','isolated_config_sha256':sha(config.read_bytes())})
    # Suppress default cluster creation on ephemeral VM; do not edit any managed database.
    cfg=P('/etc/postgresql-common/createcluster.conf')
    call(['sudo','/usr/bin/install','-d','-m','0755',cfg.parent],env=env);protected_path(cfg.parent,'dir')
    if os.path.lexists(cfg):protected_path(cfg,'file')
    cc=work/'createcluster.conf';cc.write_text((cfg.read_text() if cfg.exists() else '')+'\ncreate_main_cluster = false\n')
    call(['sudo','/usr/bin/install','-m','0644',cc,cfg],env=env);protected_path(cfg,'file')
    log=call([*rootapt,*opts,'update'],limit=240,okay=False,env=env);emit('apt-update.log',log.stdout);require(log.returncode==0,'apt update failed')
    verify_release(lists,ubuntu_key,pgdg_key,env)
    versions={}
    for m in (17,18):
        package=f'postgresql-{m}'
        info=call(['/usr/bin/apt-cache',*opts,'policy',package],env=aenv).stdout.decode()
        emit(f'apt-policy-pg{m}.txt',info.encode());versions[package]=selected_pgdg_version(info,package)
    r=call([*rootapt,*opts,'install','-y','--no-install-recommends','-o','Dpkg::Options::=--force-confold',*[f'{k}={v}' for k,v in versions.items()]],limit=420,okay=False,env=env)
    emit('apt-install.log',r.stdout);require(r.returncode==0,'apt install failed')
    for package,version in versions.items():
        actual=call(['/usr/bin/dpkg-query','-W','-f=${Status}|${Version}',package],env=env).stdout.decode().strip()
        require(actual=='install ok installed|'+version,'installed package version mismatch '+package)
    emit_json('toolchain-pg.json',{'package_versions':versions,'fingerprint':PGDG_FINGERPRINT})
def verify_apt_config(conf,empty,source,lists):
    entries={}
    for l in conf.splitlines():
        m=re.fullmatch(r'([^ ]+) "([^"]*)";',l)
        if m:entries[m[1].lower()]=m[2]
    expected={'dir::etc::parts':str(empty),'dir::etc::main':'/dev/null','dir::etc::sourcelist':str(source),'dir::etc::sourceparts':str(empty),
              'dir::state::lists':str(lists),'dir::etc::trusted':'/dev/null','dir::etc::trustedparts':str(empty),
              'dir::etc::preferences':'/dev/null','dir::etc::preferencesparts':str(empty),'apt::get::allowunauthenticated':'false',
              'acquire::allowinsecurerepositories':'false','acquire::allowdowngradetoinsecurerepositories':'false',
              'acquire::check-valid-until':'true','acquire::check-date':'true','apt::update::error-mode':'any',
              'acquire::retries':'0','acquire::https::allowredirect':'false','acquire::https::verify-peer':'true','acquire::https::verify-host':'true'}
    require(all(entries.get(k)==v for k,v in expected.items()),'effective APT trust/config mismatch')
    require(not any(k.startswith(('apt::update::pre-invoke','apt::update::post-invoke','dpkg::pre-invoke','dpkg::post-invoke')) for k in entries),'unexpected APT hooks')
def runner_postgres_count():
    r=call(['ps','-u',str(os.getuid()),'-o','comm='])
    return sum(x.strip() in ('postgres','postmaster') for x in r.stdout.decode().splitlines())
def parse_cases(s,text,pins):
    require(not re.search(r'^(FAIL |SKIP |✖ |Traceback|FATAL:)',text,re.M),'unexpected failure or skip '+s)
    if s=='domain':
        for k,n in [('tests',415),('pass',415),('fail',0),('cancelled',0),('skipped',0),('todo',0)]:
            require(re.search(r'^ℹ '+k+' '+str(n)+r'\s*$',text,re.M),'invalid Node test totals '+k)
        names=re.findall(r'^✔ (.*?) \([\d.]+ms\)\s*$',text,re.M)
    else:
        names=re.findall(r'^PASS (.+)$',text,re.M)
        if s=='fs08':
            require('AUDIT TOTAL 9 DENIED/DETECTED 9 FAILURES 0' in text and 'TOTAL SQL CASES PASSED 88' in text,'FS08 audit totals')
            require(len(names)==99 and re.fullmatch(r'dump/restore journal digest [a-f0-9]{64}',names[-2]) and names[-1]=='restored report and raw-table denial','FS08 restore controls')
            names=names[:-2]
        if s=='canonical':
            require(names[:41]==pins['documents'],'canonical documentary prefix mismatch');names=names[41:]
        require(re.search(r'\|\s+lmr_fs0[89]_disposable\s+\|\s+t\s*$',text,re.M),'private socket fixture assertion missing')
    require(len(names)==COUNTS[s] and collections.Counter(names)==collections.Counter(pins[s]),'named identity mismatch '+s)
    return names
def regression(src,work,env,major):
    pg=P(f'/usr/lib/postgresql/{major}/bin')
    require((pg/'initdb').is_file(),'PG server missing')
    versions={x:call([pg/x,'--version']).stdout.decode().strip() for x in ['postgres','pg_dump','pg_restore']}
    require(re.search(r'\b'+str(major)+r'\.\d+',versions['postgres']),'wrong PG major')
    emit_json(f'pg{major}-versions.json',versions)
    # Fresh local copies isolate wrappers that generate helper scripts.
    copy=work/f'pg{major}-src';shutil.copytree(src,copy)
    env=env|{'PG_BIN':str(pg),'PATH':str(pg)+':'+env['PATH'],'FS08_AUDIT_STRICT':'1'}
    jobs=[('domain',['node','run-review.cjs']),('fs08',['bash','postgresql/run-audit.sh']),('fs09',['bash','fs09/run-disposable.sh']),*[(s,['bash',f'fs09/run-{s}.sh',str(copy/'postgresql')]) for s in ['bridge','operations','documents','canonical']]]
    records=[]
    for s,cmd in jobs:
        require(runner_postgres_count()==0,'unexpected runner-user postgres before suite')
        t=time.monotonic()
        duration=limit_for(240,buffer=35)
        try:
            r=call(['timeout','-k','15',str(duration),*cmd],cwd=copy,env=env,limit=duration+25,okay=False)
        except subprocess.TimeoutExpired:
            emit_json(f'pg{major}-{s}.exit.json',{'exit':'TIMEOUT','runner_user_postgres_after':runner_postgres_count()})
            raise RuntimeError('suite subprocess timeout '+s)
        after=runner_postgres_count()
        emit(f'pg{major}-{s}.log',r.stdout)
        emit_json(f'pg{major}-{s}.exit.json',{'exit':r.returncode,'elapsed_seconds':round(time.monotonic()-t,2),'runner_user_postgres_after':after})
        require(after==0,'postgres cleanup incomplete')
        require(r.returncode==0,'suite failed '+s)
        text=r.stdout.decode()
        if s!='domain':require(re.search(r'PostgreSQL '+str(major)+r'\.\d+',text),'wrong reported PG engine')
        records += [{'suite':s,'name':n} for n in parse_cases(s,text,PIN['cases'])]
    require(len(records)==749,'not 749 cases');emit_json(f'pg{major}-cases.json',records)
    print(f'F07 PG{major}: 749 named cases PASS plus 2 FS08 restores',flush=True)
def inventory(env):
    return {k:sorted(call(args,env=env).stdout.decode().splitlines()) for k,args in {'containers':['docker','ps','-aq'],'volumes':['docker','volume','ls','-q'],'networks':['docker','network','ls','-q']}.items()}
def provider(work,env):
    # Never export service keys, CLI status, Docker inspect env, or CLI private logs to public Actions logs.
    before=inventory(env);require(not before['containers'],'Docker runner not empty')
    require(min(shutil.disk_usage(work).free,docker_space(env))>=8*1024**3,'insufficient runner disk for local provider')
    archive=work/'cli.tar.gz';download(PIN['supabase']['url'],archive,env=env)
    require(archive.stat().st_size==PIN['supabase']['size'] and sha(archive.read_bytes())==PIN['supabase']['sha256'],'CLI archive mismatch')
    cli=work/'supabase-cli';cli.mkdir();call(['tar','-xzf',archive,'-C',cli,'supabase'])
    binary=cli/'supabase';version=call([binary,'--version'],env=env).stdout.decode().strip()
    require(version==PIN['supabase']['version'],'CLI version mismatch')
    name='lmr-f07-'+os.environ['GITHUB_RUN_ID']+'-'+os.environ['GITHUB_RUN_ATTEMPT']
    require(re.fullmatch(r'lmr-f07-\d+-1',name),'invalid unique project id')
    project=work/name;project.mkdir()
    call([binary,'init'],cwd=project,env=env)
    require(tomllib.loads((project/'supabase/config.toml').read_text())['project_id']==name,'wrong project identity')
    okay=False;stop_rc=None;after=None
    evidence={'project':name,'cli_version':version,'archive_sha256':PIN['supabase']['sha256'],'archive_bytes':archive.stat().st_size,'health':'NOT RUN','cleanup':'NOT RUN','images':[]}
    try:
        duration=limit_for(720,buffer=25)
        r=call(['timeout','-k','15',str(duration),binary,'start','-x','realtime,studio,pgadmin-schema-diff,imgproxy,edge-runtime,logflare,vector,postgres-meta,supavisor'],cwd=project,env=env,limit=duration+25,okay=False)
        evidence['start_exit']=r.returncode
        require(r.returncode==0,'local provider startup failed (private output withheld)')
        health=call(['curl','--fail','--silent','--show-error','--max-time','15','--output','/dev/null','http://127.0.0.1:54321/auth/v1/health'],env=env,okay=False)
        evidence['health']='PASS' if health.returncode==0 else 'FAIL'
        require(health.returncode==0,'local Auth health failed')
        ids=inventory(env)['containers'];require(bool(ids),'no provider containers')
        for cid in ids:
            row=call(['docker','inspect','--format','{{.Name}}|{{.Config.Image}}|{{.Image}}|{{.State.Status}}',cid],env=env).stdout.decode().strip()
            require(row.startswith('/supabase_') and name in row,'unexpected Docker container')
            nm,tag,iid,status=row.split('|');digests=json.loads(call(['docker','image','inspect','--format','{{json .RepoDigests}}',iid],env=env).stdout)
            evidence['images'].append({'name':nm,'tag':tag,'image_id':iid,'repo_digests':digests,'status':status})
        required={'db','kong','auth','rest','storage'}
        running={v['name'].removeprefix('/supabase_').split('_',1)[0] for v in evidence['images'] if v['status']=='running'}
        require(required<=running,'required local provider containers not running')
        okay=True
    finally:
        try:
            phase('cleanup')
            stop=call(['timeout','-k','10','120',binary,'stop','--no-backup'],cwd=project,env=env,limit=140,okay=False);stop_rc=stop.returncode
            after=inventory(env)
            evidence['cleanup']='PASS' if stop_rc==0 and before==after else 'FAIL'
        finally:
            evidence.update(stop_exit=stop_rc,before=before,after=after);emit_json('provider-readiness-cleanup.json',evidence)
        require(evidence['cleanup']=='PASS','provider cleanup verification failed')
    require(okay,'provider failed')
def main():
    # Explicit allowlist; exclude GITHUB_TOKEN, secrets, SUPABASE_*, DATABASE_URL, PG* and personal HOME.
    with tempfile.TemporaryDirectory(prefix='lmr-f07-') as td:
        work=P(td);home=work/'home';home.mkdir(mode=0o700)
        env={'HOME':str(home),'PATH':'/usr/local/bin:/usr/bin:/bin','LANG':'C.UTF-8','LC_ALL':'C.UTF-8','TMPDIR':str(work),'PYTHONDONTWRITEBYTECODE':'1','CI':'true','NO_COLOR':'1'}
        phase('preflight');src=scoped_preflight(work);capacity(work,env)
        phase('tools');emit_json('toolchain-node.json',provision_tools(work,env))
        phase('packages');provision_pg(work,env)
        phase('pg17');regression(src,work,env,17)
        phase('pg18');regression(src,work,env,18)
        phase('provider');provider(work,env)
        require(remaining()>0,'cleanup budget exhausted')
        emit_json('runtime-envelope.json',{'phase_seconds':PHASE_SECONDS,'elapsed_seconds':round(time.monotonic()-START,2),'cleanup_reserve_seconds':250})
        emit_json('gate-result.json',{'candidate_sha':CANDIDATE,'workflow_sha':os.environ['GITHUB_WORKFLOW_SHA'],'run_id':os.environ['GITHUB_RUN_ID'],'pg17_named':749,'pg18_named':749,'fs08_restore_per_engine':2,'provider_readiness':'PASS','provider_cleanup':'PASS','gate':'execution evidence PASS; reviewer and owner acceptance pending'})
        print('F07_EXECUTION_COMPLETE',flush=True)
if __name__=='__main__':
    try:main()
    except Exception as e:
        # No exception dumps or subprocess output outside explicitly selected evidence.
        print('F07_EXECUTION_FAILED '+type(e).__name__+': '+str(e),flush=True)
        sys.exit(1)
