"""Financial regression for the pushed revision. Import only for offline tests."""
import hashlib, importlib.util, json, os, pathlib, re, subprocess, sys, tempfile
P = pathlib.Path
ROOT = P(__file__).resolve().parents[3]
BASE = '8749931ff92ccb1d149000a30b5f01c0a54ccacf'
BRANCH = 'feature/p2-financial-stewardship-v2'
REPO = 'akosiboykambyo-tech/liturgical-ministry-registry'
FLOW = '.github/workflows/financial-regression.yml'
PREFIX = 'tools/financial-review/'
HASHES = {
    "continuous/provider.py": "79cf310c00c6be4fc0b2cb7c554a2693a8ef5f02e56777d008c16e8e280faa5c",
    "fs09/e02-provider-probe.py": "ef94c41621ce50967b77b475d60bbce87c01371a028bb81e31e591c678a9a06e",
    "f02/key-guard.py": "e40ebc994b9fa3bc1ef24b355569241f49321e81da3a991e07d8cd8d70dc65bd",
    "f02/run.py": "96ef306c069a48606560d9e48f47ec466165db05d6057ab26386db6dd44b8ba0",
    "f02/provider.py": "357635858a98476c8bb8066682aa0f28cd0039dbebee2795acfabdb91233e262",
    "f07/run.py": "9fbe348eddaf7648da6385f038d7177bcf1b2c795fb35baa97f8ffba71d9fc53",
    "f07/pins.json": "5071ab730212701188db164d1c9e7f625202f1753d7be8318b87582b8e6b8c68"
}
sha = lambda b: hashlib.sha256(b).hexdigest()

def require(value, reason):
    if not value:
        raise RuntimeError(reason)

def load(base, path):
    file = base / path
    require(sha(file.read_bytes()) == HASHES[path], 'dependency drift '+path)
    spec = importlib.util.spec_from_file_location('review_'+file.stem, file)
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module

def event(e, payload, head):
    ref = 'refs/heads/'+BRANCH
    expected = dict(GITHUB_REPOSITORY=REPO, GITHUB_REF=ref, GITHUB_SHA=head,
                    GITHUB_WORKFLOW_SHA=head, GITHUB_WORKFLOW_REF=REPO+'/'+FLOW+'@'+ref,
                    GITHUB_EVENT_NAME='push', GITHUB_RUN_ATTEMPT='1', GITHUB_ACTIONS='true',
                    RUNNER_OS='Linux', RUNNER_ARCH='X64', RUNNER_ENVIRONMENT='github-hosted')
    require(all(e.get(k)==v for k,v in expected.items()), 'unexpected runner or event')
    require(re.fullmatch('[0-9a-f]{40}',head) and re.fullmatch('[0-9]+',e['GITHUB_RUN_ID']), 'identity')
    require(payload['ref']==ref and payload['after']==head and payload['repository']['full_name']==REPO
            and payload['repository']['private'] is False, 'public target required')
    require(all(payload[k] is False for k in ('forced','created','deleted')), 'unexpected ref change')

def exclusions(raw, pins):
    require(json.loads(raw)['git']['deploymentEnabled']=={BRANCH:False,'chore/agency-studio-integration':False},
            'deployment exclusions changed')
    require(hashlib.sha1(b'blob '+str(len(raw)).encode()+b'\0'+raw).hexdigest()==pins['vercel_blob'], 'vercel drift')

def sources(names, pins):
    paths=set()
    for name in names:
        path=P(name)
        require(not path.is_absolute() and '..' not in path.parts and str(path)==name and name!='.', 'unsafe input')
        if path.parts[0] not in ('f02','f07','continuous'):
            paths.add(name)
    require(len(pins['blobs'])==179 and set(pins['blobs'])<=paths, 'inherited input removed')
    return sorted(paths)

def stage(f, head, dest):
    index={}
    for row in f.git('ls-tree','-rz',head,'--',PREFIX).split(b'\0'):
        if not row:continue
        meta,path=row.decode().split('\t',1)
        mode,kind,oid=meta.split()
        require(mode in ('100644','100755') and kind=='blob' and path.startswith(PREFIX),'nonregular input')
        index[path[len(PREFIX):]]=oid
    selected=sources(index,f.PIN)
    for name in selected:
        raw=f.git('cat-file','blob',index[name])
        require(f.blob(raw)==index[name],'blob mismatch')
        target=dest/name
        target.parent.mkdir(parents=True,exist_ok=True)
        target.write_bytes(raw)
    seen=set()
    for name in f.MANIFESTS:
        manifest=dest/name
        original=f.git('show',BASE+':'+PREFIX+name).decode().splitlines()
        lines=manifest.read_text().splitlines()
        require({P(x.split(maxsplit=1)[1]) for x in original} <=
                {P(x.split(maxsplit=1)[1]) for x in lines}, 'manifest dropped an inherited file')
        for line in lines:
            digest,rel=line.split(maxsplit=1)
            require(not P(rel).is_absolute() and '..' not in P(rel).parts,'unsafe manifest')
            target=manifest.parent/rel
            require((name,target) not in seen and sha(target.read_bytes())==digest,'duplicate or stale manifest')
            seen.add((name,target))
    require(len(seen)>=40,'manifest coverage dropped')
    return {'source_count':len(selected),'manifest_count':len(seen),
            'changed_inputs':[n for n in selected if index[n]!=f.PIN['blobs'].get(n)],
            'tree':f.git('rev-parse',head+':tools/financial-review').decode().strip()}

def execute(mode,f,base,work,src,env):
    if mode=='database':
        f.phase('tools')
        f.emit_json('toolchain-node.json',f.provision_tools(work,env))
        f.phase('packages')
        guard=load(base,'f02/key-guard.py')
        load(base,'f02/run.py').key_and_packages(f,guard,work,env)
        for major in (17,18):
            f.phase('pg'+str(major))
            f.regression(src,work,env,major)
    elif mode=='provider':
        f.phase('provider')
        load(base,'continuous/provider.py').provider(f,work,env)
        require(f.PHASE=='cleanup','cleanup absent')
    else:
        raise RuntimeError('unknown phase')
    require(f.remaining()>0,'deadline expired')

def main(mode):
    require(os.geteuid()!=0 and mode in ('database','provider'),'invalid invocation')
    base=ROOT/PREFIX
    for path,digest in HASHES.items():
        require(sha((base/path).read_bytes())==digest,'dependency changed '+path)
    f=load(base,'f07/run.py')
    f.PHASE_SECONDS={'preflight':120,'tools':360,'packages':1150,'pg17':1690,'pg18':2220,'provider':840,'cleanup':1080}
    f.phase('preflight')
    head=f.git('rev-parse','HEAD').decode().strip()
    event(os.environ,json.loads(P(os.environ['GITHUB_EVENT_PATH']).read_text()),head)
    require(f.PIN['candidate']==BASE and f.git('merge-base',BASE,head).decode().strip()==BASE,'baseline ancestry')
    exclusions(f.git('show',head+':vercel.json'),f.PIN)
    for name,digest in f.PIN['blobs'].items():
        require(f.git('rev-parse',BASE+':'+PREFIX+name).decode().strip()==digest,'baseline mismatch')
    with tempfile.TemporaryDirectory(prefix='financial-check-') as td:
        work=P(td)
        home=work/'home'
        home.mkdir(mode=0o700)
        env=dict(HOME=str(home),TMPDIR=td,PATH='/usr/local/bin:/usr/bin:/bin',LANG='C.UTF-8',
                 LC_ALL='C.UTF-8',CI='true',NO_COLOR='1',PYTHONDONTWRITEBYTECODE='1')
        src=work/'src'
        info=stage(f,head,src)
        identity=dict(baseline=BASE,tested_sha=head,run_id=os.environ['GITHUB_RUN_ID'],mode=mode,attempt=1)
        f.emit_json('financial-provenance.json',identity|info)
        f.capacity(work,env)
        execute(mode,f,base,work,src,env)
    f.emit_json('financial-result.json',identity|{'result':'PASS','release_authorized':False})

if __name__=='__main__':
    require(len(sys.argv)==2,'one mode required')
    main(sys.argv[1])
