"""Offline E02-A proposal. No workflow entry point. Requires the approved F07 module."""
import json
import os
import re
import shutil
import subprocess
import tomllib


def verify_version(f, binary, env):
    expected = f.PIN['supabase']['version']
    f.require(expected == '2.84.2', 'unexpected CLI pin')
    try:
        result = subprocess.run(
            [str(binary), '--version'], env=env, stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=f.limit_for(30),
        )
    except (subprocess.TimeoutExpired, OSError) as exc:
        f.emit_json('f02-cli-version.json', {'outcome': type(exc).__name__})
        raise RuntimeError('CLI version probe failed') from None
    # Only a single exact version with an optional normal line ending is valid.
    out = result.stdout
    token = expected.encode('ascii')
    exact = out in (token, token + b'\n', token + b'\r\n')
    ok = result.returncode == 0 and exact
    f.emit_json('f02-cli-version.json', {
        'expected': expected, 'exit': result.returncode, 'stdout_exact': exact,
        'stdout_bytes': len(out), 'stderr_bytes': len(result.stderr),
        'outcome': 'PASS' if ok else 'FAIL',
    })
    f.require(result.returncode == 0, 'CLI version command failed')
    f.require(exact, 'CLI version mismatch on stdout')
    return expected


EXPECTED = ['three distinct genuine password logins', 'provider session bound to authenticated subject', 'distinct observer session', 'tampered signature denied', 'substituted subject denied', 'anonymous API credential denied', 'maker synthetic capability allowed', 'mutable metadata cannot grant synthetic capability', 'observer cannot assume maker capability', 'unassigned authenticated identity denied', 'provider signout removes live session', 'old signed token denied after live-session revocation', 'unrelated observer session remains valid']
def parse_results(data):
    lines=data.decode('utf-8').splitlines()
    expected=['PASS E02-A offline claim contract (12 assertions)']
    expected+=['PASS E02-A '+x for x in EXPECTED]
    expected+=['E02_A_LIVE_NAMED_CASES=13','FINANCIAL_GATEWAY_INTEGRATION=NOT_RUN','FULL_E02_ACCEPTANCE=PENDING']
    if lines!=expected:
        raise RuntimeError('unexpected E02-A result sequence')
    return list(EXPECTED)

def report_failure(f,code,data):
    # Reconstruct approved labels only. Never forward probe bytes or stderr.
    allowed={'PASS E02-A '+name for name in EXPECTED}
    lookup={line.encode('ascii'):line for line in allowed}
    passed=[]
    for line in data.split(b'\n'):
        label=lookup.get(line.removesuffix(b'\r'))
        if label is not None and label not in passed:
            passed.append(label)
    f.emit_json('e02-a-failure.json',{'exit':code,'passed':passed})

def identity(f,binary,project,env):
    import sys
    from pathlib import Path
    status=project/'private-status.json'
    probe=Path(__file__).resolve().parents[1]/'fs09/e02-provider-probe.py'
    f.require(f.sha(probe.read_bytes())=='ef94c41621ce50967b77b475d60bbce87c01371a028bb81e31e591c678a9a06e','unexpected probe')
    try:
        with status.open('xb') as private:
            os.fchmod(private.fileno(),0o600)
            subprocess.run([binary,'status','-o','json'],cwd=project,env=env,
                           check=True,timeout=f.limit_for(20),stdout=private,stderr=subprocess.DEVNULL)
        ctx=dict(env,GITHUB_ACTIONS=os.environ['GITHUB_ACTIONS'],RUNNER_ENVIRONMENT=os.environ['RUNNER_ENVIRONMENT'])
        try:
            result=subprocess.run([sys.executable,'-IB',str(probe),str(status),project.name],
                cwd=project,env=ctx,check=False,timeout=f.limit_for(180),
                stdout=subprocess.PIPE,stderr=subprocess.DEVNULL)
        except subprocess.TimeoutExpired as exc:
            report_failure(f,None,exc.stdout or b'')
            raise RuntimeError('E02-A probe timed out') from None
        if result.returncode != 0:
            report_failure(f,result.returncode,result.stdout)
            raise RuntimeError('E02-A probe failed')
        try:
            return parse_results(result.stdout)
        except (UnicodeDecodeError, RuntimeError):
            report_failure(f,0,result.stdout)
            raise RuntimeError('invalid E02-A evidence') from None
    finally:
        status.unlink(missing_ok=True)

def check_name(nm,name):
    if not re.fullmatch(r'/supabase_[a-z0-9]+_'+re.escape(name),nm):
        raise RuntimeError('unexpected Docker container')

def check_running(images,name):
    required={'/supabase_'+service+'_'+name for service in ('db','kong','auth','rest','storage')}
    running={v['name'] for v in images if v['status']=='running'}
    if not required<=running:
        raise RuntimeError('required local provider containers not running')

def provider(f, work, env):
    # f is the hash-verified F07 module already loaded by the F02 caller.
    inventory, require, docker_space = f.inventory, f.require, f.docker_space
    download, PIN, sha, call = f.download, f.PIN, f.sha, f.call
    limit_for, phase, emit_json = f.limit_for, f.phase, f.emit_json
    # Never export service keys, CLI status, Docker inspect env, or CLI private logs to public Actions logs.
    before=inventory(env);require(not before['containers'],'Docker runner not empty')
    require(min(shutil.disk_usage(work).free,docker_space(env))>=8*1024**3,'insufficient runner disk for local provider')
    archive=work/'cli.tar.gz';download(PIN['supabase']['url'],archive,env=env)
    require(archive.stat().st_size==PIN['supabase']['size'] and sha(archive.read_bytes())==PIN['supabase']['sha256'],'CLI archive mismatch')
    cli=work/'supabase-cli';cli.mkdir();call(['tar','-xzf',archive,'-C',cli,'supabase'])
    binary = cli / 'supabase'
    version = verify_version(f, binary, env)
    name='lmr-e02-'+os.environ['GITHUB_RUN_ID']+'a'+os.environ['GITHUB_RUN_ATTEMPT']
    require(re.fullmatch(r'lmr-e02-[0-9]+a1',name),'invalid unique project id')
    project=work/name;project.mkdir()
    call([binary,'init'],cwd=project,env=env)
    require(tomllib.loads((project/'supabase/config.toml').read_text())['project_id']==name,'wrong project identity')
    okay=False;stop_rc=None;after=None
    evidence={'project':name,'cli_version':version,'archive_sha256':PIN['supabase']['sha256'],'archive_bytes':archive.stat().st_size,'health':'NOT RUN','cleanup':'NOT RUN','images':[]}
    try:
        duration=limit_for(560,buffer=255)
        r=call(['timeout','-k','15',str(duration),binary,'start','-x','realtime,studio,pgadmin-schema-diff,imgproxy,edge-runtime,logflare,vector,postgres-meta,supavisor'],cwd=project,env=env,limit=duration+25,okay=False)
        evidence['start_exit']=r.returncode
        require(r.returncode==0,'local provider startup failed (private output withheld)')
        health=call(['curl','--fail','--silent','--show-error','--max-time','15','--output','/dev/null','http://127.0.0.1:54321/auth/v1/health'],env=env,okay=False)
        evidence['health']='PASS' if health.returncode==0 else 'FAIL'
        require(health.returncode==0,'local Auth health failed')
        ids=inventory(env)['containers'];require(bool(ids),'no provider containers')
        for cid in ids:
            row=call(['docker','inspect','--format','{{.Name}}|{{.Config.Image}}|{{.Image}}|{{.State.Status}}',cid],env=env).stdout.decode().strip()
            nm,tag,iid,status=row.split('|')
            check_name(nm,name)
            digests=json.loads(call(['docker','image','inspect','--format','{{json .RepoDigests}}',iid],env=env).stdout)
            evidence['images'].append({'name':nm,'tag':tag,'image_id':iid,'repo_digests':digests,'status':status})
        check_running(evidence['images'],name)
        evidence['e02_names']=identity(f,binary,project,env)
        evidence['financial_gateway']='NOT RUN'
        evidence['full_e02']='PENDING'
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
