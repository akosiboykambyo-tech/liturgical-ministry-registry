// Isolated synthetic review only. Requires Node >=22.13 and TypeScript 5.8.3 on PATH.
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');
const crypto = require('node:crypto');
const {spawnSync}=require('node:child_process');
const major=Number(process.versions.node.split('.')[0]);
if (major<22 || (major===22 && Number(process.versions.node.split('.')[1])<13)) throw Error('Node >=22.13 required');
const temp=fs.mkdtempSync(path.join(os.tmpdir(),'lmr-fs07-review-'));
function run(args,options={}) {
  const result=spawnSync(args[0],args.slice(1),{cwd:temp,encoding:'utf8',...options});
  if(result.error) throw result.error;
  if(result.status!==0) throw Error(`${args[0]} failed: ${result.stderr||''}`);
  return result.stdout;
}
try {
  // Exact source paths from the approved archive, not caller-provided input.
  for (const dir of ['src','adapter','tests','demo','docs']) fs.cpSync(path.join(__dirname,dir),path.join(temp,dir),{recursive:true});
  for(const f of fs.readdirSync(path.join(temp,'src'))) {
    if (!f.endsWith('.ts.txt')) throw Error('Unexpected source file '+f);
    fs.renameSync(path.join(temp,'src',f),path.join(temp,'src',f.slice(0,-4)));
  }
  for(const f of ['package.json','tsconfig.json','SHA256SUMS']) fs.copyFileSync(path.join(__dirname,f),path.join(temp,f));
  fs.copyFileSync(path.join(__dirname,'APPROVED-BASELINE.md'),path.join(temp,'README.md'));
  // Verify all archived source/test/adapter/documentation bytes. Dist is regenerated.
  const rows=fs.readFileSync(path.join(temp,'SHA256SUMS'),'utf8').trim().split(/\r?\n/);
  let checked=0;
  for(const row of rows) {
    const match=/^([0-9a-f]{64})  \.\/(.+)$/.exec(row);
    if(!match) throw Error('Invalid manifest row');
    const [,want,rel]=match;
    if(rel.startsWith('dist/')) continue;
    if(path.isAbsolute(rel)||rel.split('/').includes('..')) throw Error('Unsafe manifest path');
    const got=crypto.createHash('sha256').update(fs.readFileSync(path.join(temp,rel))).digest('hex');
    if(got!==want) throw Error('Approved source hash mismatch: '+rel);
    checked++;
  }
  console.log('Verified '+checked+' original non-dist checksums.');
  // Windows uses shell resolution for the installed tsc.cmd only; fixed commands, no user inputs.
  const shell=process.platform==='win32';
  const version=run(['tsc','--version'],{shell}).trim();
  if(version!=='Version 5.8.3') throw Error('Expected isolated TypeScript 5.8.3; got '+version);
  run(['tsc','-p','tsconfig.json'],{shell,stdio:'inherit'});
  const tests=fs.readdirSync(path.join(temp,'tests')).filter(x=>x.endsWith('.test.cjs')).map(x=>path.join('tests',x));
  run([process.execPath,'--test',...tests],{stdio:'inherit'});
} finally { fs.rmSync(temp,{recursive:true,force:true}); }
