"""F07 one-time hosted review mechanism. Do not run outside the reviewed Actions job.
All database activity is synthetic and local to the ephemeral runner. No hosted services.
"""
import base64, collections, hashlib, json, os, pathlib, re, shutil, subprocess, sys, tempfile, time, tomllib
P=pathlib.Path
ROOT=P(__file__).resolve().parents[3]
PIN=json.loads(P(__file__).with_name('pins.json').read_text())
CANDIDATE=PIN['candidate']
FILES=['.github/workflows/f07-candidate-bound.yml','tools/financial-review/f07/pins.json','tools/financial-review/f07/run.py']
COUNTS={'domain':415,'fs08':97,'fs09':82,'bridge':24,'operations':46,'documents':41,'canonical':44}
MANIFESTS=['postgresql/SHA256SUMS',*['fs09/'+m for m in ['SHA256SUMS','BRIDGE-SHA256SUMS','OPERATIONS-SHA256SUMS','DOCUMENTS-SHA256SUMS','CANONICAL-SHA256SUMS']]]
def require(ok,reason):
    if not ok: raise RuntimeError(reason)
def sha(b): return hashlib.sha256(b).hexdigest()
def blob(b): return hashlib.sha1(b'blob '+str(len(b)).encode()+b'\0'+b).hexdigest()
def call(args,*,cwd=None,env=None,limit=120,okay=True):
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
def validate_event(e,event,head,parents,diff,workflow_sha):
    require(e.get('GITHUB_ACTIONS')=='true' and e.get('RUNNER_ENVIRONMENT')=='github-hosted' and e.get('RUNNER_OS')=='Linux' and e.get('RUNNER_ARCH')=='X64','standard Linux hosted runner required')
    require(e.get('GITHUB_REPOSITORY')==PIN['repository'] and e.get('GITHUB_REF')=='refs/heads/'+PIN['branch'],'wrong repository/ref')
    require(e.get('GITHUB_EVENT_NAME')=='push' and e.get('GITHUB_RUN_ATTEMPT')=='1','no dispatch or repeat attempts')
    require(event.get('repository',{}).get('full_name')==PIN['repository'] and event['repository'].get('private') is False,'public repository prerequisite failed')
    require(event.get('before')==CANDIDATE and event.get('after')==head==e.get('GITHUB_SHA')==workflow_sha,'wrong trigger or workflow SHA')
    require(parents==[CANDIDATE],'single exact candidate parent required')
    require(sorted(diff)==sorted(['A\t'+f for f in FILES]),'not the exact three additive publication paths')
    require(all(event.get(k) is False for k in ('forced','deleted','created')),'not an existing-branch fast-forward push')
    require(re.fullmatch(r'\d+',e.get('GITHUB_RUN_ID','')) is not None,'invalid run ID')
def scoped_preflight(work):
    require(os.geteuid()!=0,'runner must be unprivileged')
    e=os.environ
    event=json.loads(P(e['GITHUB_EVENT_PATH']).read_text())
    head=git('rev-parse','HEAD').decode().strip()
    # Shallow checkout depth 2 still contains the candidate parent/tree.
    parents=git('rev-list','--parents','-n','1',head).decode().split()[1:]
    diff=git('diff','--name-status','--no-renames',CANDIDATE,head).decode().splitlines()
    validate_event(e,event,head,parents,diff,e.get('GITHUB_WORKFLOW_SHA'))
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
    pr={'candidate_sha':CANDIDATE,'trigger_sha':head,'workflow_sha':e['GITHUB_WORKFLOW_SHA'],'run_id':e['GITHUB_RUN_ID'],'run_attempt':e['GITHUB_RUN_ATTEMPT'],'repository':e['GITHUB_REPOSITORY'],'ref':e['GITHUB_REF'],'runner_environment':e['RUNNER_ENVIRONMENT'],'runner_os':e['RUNNER_OS'],'runner_arch':e['RUNNER_ARCH'],'runner_image':e.get('ImageOS'),'runner_image_version':e.get('ImageVersion'),'changed_paths':diff,'verified_blobs':179,'verified_manifest_entries':manifest_count,'source_manifest_sha256':sha(P(__file__).with_name('pins.json').read_bytes())}
    emit_json('provenance.json',pr);return src
def download(url,path,limit=120):
    call(['curl','--fail','--silent','--show-error','--location','--proto','=https','--proto-redir','=https','--max-time',str(limit),url,'-o',path],limit=limit+10)
def provision_tools(work,env):
    node=work/'node.tar.xz'; ts=work/'ts.tgz'
    download(PIN['node']['url'],node)
    require(sha(node.read_bytes())==PIN['node']['sha256'],'Node archive digest')
    download(PIN['typescript']['url'],ts)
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
            require(not pending,'pub without fingerprint');pending=True
        elif row[0]=='fpr' and pending:
            require(len(row)>9,'invalid key fingerprint');prim.append(row[9]);pending=False
    require(not pending and len(prim)==1,'exactly one primary key required')
    return prim[0]
def provision_pg(work,env):
    key=work/'pgdg.asc'; ghome=work/'gnupg';ghome.mkdir(mode=0o700)
    download(PIN['pgdg']['url'],key)
    r=call(['gpg','--no-options','--batch','--homedir',ghome,'--with-colons','--show-keys',key])
    require(key_fingerprint(r.stdout)==PIN['pgdg']['fingerprint'],'PGDG trust-anchor mismatch')
    # The runner's existing sources can include a PGDG definition; isolate apt to
    # verified Ubuntu source files and the newly fingerprint-pinned PGDG source.
    sources=[P('/etc/apt/sources.list'),*P('/etc/apt/sources.list.d').glob('*.list'),*P('/etc/apt/sources.list.d').glob('*.sources')]
    selected=[]
    for p in sources:
        if not p.is_file():continue
        txt=p.read_text(errors='strict')
        active='\n'.join(line for line in txt.splitlines() if not line.lstrip().startswith('#'))
        hosts=re.findall(r'https?://([^/\s]+)',active)
        if hosts and all(h=='ubuntu.com' or h.endswith('.ubuntu.com') for h in hosts):
            require('trusted=yes' not in active.lower() and not re.search(r'^Trusted:\s*yes',active,re.M|re.I),'insecure Ubuntu source')
            selected.append(p)
    require(bool(selected),'no official Ubuntu apt source file found')
    source_dir=P('/etc/apt/f07-isolated-'+os.environ['GITHUB_RUN_ID'])
    require(not source_dir.exists(),'unexpected apt source directory')
    call(['sudo','install','-d','-m','0755',source_dir])
    for i,p in enumerate(selected):
        call(['sudo','install','-m','0644',p,source_dir/(str(i)+(p.suffix or '.list'))])
    opts=['-o','Dir::Etc::sourcelist=/dev/null','-o','Dir::Etc::sourceparts='+str(source_dir),'-o','APT::Get::AllowUnauthenticated=false']
    # Configure only this disposable runner; no managed service credentials or remote DB.
    call(['sudo','install','-d','-m','0755','/usr/share/postgresql-common/pgdg'])
    call(['sudo','install','-m','0644',key,'/usr/share/postgresql-common/pgdg/f07.asc'])
    listfile=work/'f07-pgdg.list';listfile.write_text('deb [signed-by=/usr/share/postgresql-common/pgdg/f07.asc] https://apt.postgresql.org/pub/repos/apt noble-pgdg main\n')
    call(['sudo','install','-m','0644',listfile,source_dir/'f07-pgdg.list'])
    # Apt may create local system clusters; suppress newly created defaults, then use only private runner sockets.
    cfg=P('/etc/postgresql-common/createcluster.conf')
    call(['sudo','install','-d','-m','0755',cfg.parent])
    cc=work/'createcluster.conf';cc.write_text((cfg.read_text() if cfg.exists() else '')+'\ncreate_main_cluster = false\n')
    call(['sudo','install','-m','0644',cc,cfg])
    log=call(['sudo','apt-get',*opts,'update'],limit=240,okay=False);emit('apt-update.log',log.stdout);require(log.returncode==0,'apt update failed')
    # Require PGDG package version (not any distro fallback), using signed apt metadata.
    versions={}
    for m in (17,18):
        package=f'postgresql-{m}'
        info=call(['apt-cache',*opts,'policy',package]).stdout.decode()
        version=re.search(r'^\s*Candidate:\s*(\S+)',info,re.M)
        require(version is not None and 'pgdg' in version.group(1) and 'https://apt.postgresql.org/pub/repos/apt' in info,'expected PGDG candidate package '+package)
        versions[package]=version.group(1);emit(f'apt-policy-pg{m}.txt',info.encode())
    r=call(['sudo','env','DEBIAN_FRONTEND=noninteractive','apt-get',*opts,'install','-y','--no-install-recommends','-o','Dpkg::Options::=--force-confold',*[f'{k}={v}' for k,v in versions.items()]],limit=420,okay=False)
    emit('apt-install.log',r.stdout);require(r.returncode==0,'apt install failed')
    emit_json('toolchain-pg.json',{'package_versions':versions,'fingerprint':PIN['pgdg']['fingerprint']})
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
        r=call(['timeout','-k','15','240',*cmd],cwd=copy,env=env,limit=265,okay=False)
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
    require(shutil.disk_usage(work).free>=8*1024**3,'insufficient runner disk for local provider')
    archive=work/'cli.tar.gz';download(PIN['supabase']['url'],archive)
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
        r=call(['timeout','-k','15','720',binary,'start','-x','realtime,studio,pgadmin-schema-diff,imgproxy,edge-runtime,logflare,vector,postgres-meta,supavisor'],cwd=project,env=env,limit=745,okay=False)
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
        src=scoped_preflight(work)
        emit_json('toolchain-node.json',provision_tools(work,env))
        provision_pg(work,env)
        regression(src,work,env,17);regression(src,work,env,18)
        provider(work,env)
        emit_json('gate-result.json',{'candidate_sha':CANDIDATE,'workflow_sha':os.environ['GITHUB_WORKFLOW_SHA'],'run_id':os.environ['GITHUB_RUN_ID'],'pg17_named':749,'pg18_named':749,'fs08_restore_per_engine':2,'provider_readiness':'PASS','provider_cleanup':'PASS','gate':'execution evidence PASS; reviewer and owner acceptance pending'})
        print('F07_EXECUTION_COMPLETE',flush=True)
if __name__=='__main__':
    try:main()
    except Exception as e:
        # No exception dumps or subprocess output outside explicitly selected evidence.
        print('F07_EXECUTION_FAILED '+type(e).__name__+': '+str(e),flush=True)
        sys.exit(1)
