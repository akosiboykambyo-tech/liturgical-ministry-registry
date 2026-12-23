"""Offline F02 proposal. No workflow entry point. Requires the approved F07 module."""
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
