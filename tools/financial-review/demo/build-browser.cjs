/* Offline bundle builder: uses only local compiled CommonJS and synthetic fixtures. */
const fs=require('node:fs'),path=require('node:path');const root=path.resolve(__dirname,'..');
const modules=Object.fromEntries(fs.readdirSync(path.join(root,'dist')).filter(x=>x.endsWith('.js')).map(x=>['./'+x.slice(0,-3),fs.readFileSync(path.join(root,'dist',x),'utf8')]));
// Fixture proof hashes are generated in Node during bundle construction, not supplied by a real document.
let fixture=fs.readFileSync(path.join(root,'tests/fs02-fixtures.cjs'),'utf8').replace("require('../dist')","require('./index')").replace("require('node:crypto').createHash('sha256').update('SYNTHETIC:'+id).digest('hex')","syntheticHash(id)");
const entries=Object.entries({...modules,'./fixtures':fixture}).map(([k,v])=>`${JSON.stringify(k)}:function(module,exports,require){\n${v}\n}`).join(',\n');
const loader=`const syntheticHash=id=>Array.from(new TextEncoder().encode('FIXTURE:'+id)).map(x=>x.toString(16).padStart(2,'0')).join('').padEnd(64,'0').slice(0,64);\nconst modules={${entries}};const cache={};function require(k){if(cache[k])return cache[k].exports;const module={exports:{}};cache[k]=module;modules[k](module,module.exports,require);return module.exports;}\n`;
const html=fs.readFileSync(path.join(__dirname,'review-template.html'),'utf8').replace('/* LOCAL_BUNDLE */',()=>loader).replace('/* LOCAL_UI */',()=>fs.readFileSync(path.join(__dirname,'review-ui.js'),'utf8'));fs.writeFileSync(path.join(root,'demo','receipt-management-review.html'),html);
