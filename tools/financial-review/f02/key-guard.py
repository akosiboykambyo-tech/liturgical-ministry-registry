"""Offline prototype: authenticate exact PGDG public bytes and export only approved key.
No network, sudo, package installation or runner action. Run with local input and fresh output.
"""
import argparse, hashlib, os, pathlib, subprocess, tempfile
FP='B97B0AFCAA1A47F044F244A07FCC7D46ACCC4CF8'
DIGEST='0144068502a1eddd2a0280ede10ef607d1ec592ce819940991203941564e8e76'
def check(ok,msg):
    if not ok: raise ValueError(msg)
def run(args,home):
    r=subprocess.run(['/usr/bin/gpg','--no-options','--batch','--no-autostart','--homedir',str(home),*args], stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=20)
    check(r.returncode==0,'GnuPG command failed')
    return r.stdout
def inspect(data):
    records=[l.split(':') for l in data.decode().splitlines()]
    pubs=[i for i,r in enumerate(records) if r[0]=='pub']
    check(len(pubs)==1 and not any(r[0] in ('sec','ssb') for r in records),'unexpected key count/type')
    i=pubs[0]; check(records[i][1] not in ('r','e','d','i'),'invalid primary key status')
    fps=[r[9] for r in records[i+1:] if r[0]=='fpr']
    check(bool(fps) and fps[0]==FP,'fingerprint mismatch')
def export_key(source,output):
    raw=source.read_bytes()
    check(hashlib.sha256(raw).hexdigest()==DIGEST,'armor byte digest mismatch')
    check(not output.exists() and not output.is_symlink(),'output already exists')
    with tempfile.TemporaryDirectory(prefix='f02-gnupg-') as td:
        home=pathlib.Path(td)
        inspect(run(['--with-colons','--show-keys',str(source.resolve())],home))
        # Exact byte pin and single public fingerprint precede agentless import-export.
        # No private key or additional primary key is accepted.
        key=run(['--import-options','import-export','--import',str(source.resolve())],home)
        check(bool(key),'empty export')
        tmp=home/'export.gpg';tmp.write_bytes(key)
        inspect(run(['--with-colons','--show-keys',str(tmp)],home))
        fd=os.open(output,os.O_WRONLY|os.O_CREAT|os.O_EXCL|os.O_NOFOLLOW,0o600)
        with os.fdopen(fd,'wb') as f:f.write(key)
        print('PASS approved PGDG public-key export',FP,hashlib.sha256(key).hexdigest())
if __name__=='__main__':
    a=argparse.ArgumentParser();a.add_argument('source',type=pathlib.Path);a.add_argument('output',type=pathlib.Path);x=a.parse_args();export_key(x.source,x.output)
