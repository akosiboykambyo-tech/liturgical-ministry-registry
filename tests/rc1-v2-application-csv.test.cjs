const assert = require("node:assert/strict");
const {test}=require("node:test");
const fs=require("node:fs");
const path=require("node:path");
const Module=require("node:module");
const ts=require("typescript");
const root=path.resolve(__dirname,"..");
const loaded=new Map();
function load(file){
  const full=path.resolve(root,file);
  if(loaded.has(full))return loaded.get(full).exports;
  const m=new Module(full,module);
  m.filename=full;m.paths=module.paths;loaded.set(full,m);
  m.require=request=>{
    if(request.startsWith("@/"))return load(request.slice(2)+".ts");
    if(request.startsWith("."))return load(path.relative(root,path.resolve(path.dirname(full),request+".ts")));
    return require(request);
  };
  m._compile(ts.transpileModule(fs.readFileSync(full,"utf8"),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2020,esModuleInterop:true}}).outputText,full);
  return m.exports;
}
const {parseRegistryCsv:parse}=load("lib/registry-v2-csv.ts");
const header="First Name,Last Name,Parish,Ministry\r\n";
const row='Maria,Santos,St. Clare of Assissi Parish,"MLC; MLM"';
const bytes=text=>Buffer.from(text,"utf8");
test("legacy template supports aliases, quoted multiple ministries and separately chosen year",()=>{
  const rows=parse(bytes("\ufeff"+header+row+"\r\n"),2026);
  assert.deepEqual(rows,[{first_name:"Maria",last_name:"Santos",parish:"St. Clare of Assisi Parish",ministries:["Ministry of Lectors and Commentators","Ministry of Liturgical Music"],service_year:2026,notes:null}]);
});
test("source ordinals preserved including duplicate, blank, invalid ministry and width",()=>{
  const rows=parse(bytes(header+row+"\r\n"+row+"\r\n\r\nJuan,Dela Cruz,San Bartolome Parish,Lector\r\nExtra,Column,San Bartolome Parish,MBG,extra\r\n"),2026);
  assert.equal(rows.length,5);assert.deepEqual(rows[0],rows[1]);assert.equal(rows[2].first_name,"");assert.deepEqual(rows[3].ministries,[]);assert.equal(rows[4].first_name,"");
});
test("rejects duplicate headers, invalid UTF8, malformed quotes, oversized file and row limit",()=>{
  assert.throws(()=>parse(bytes("First Name,First Name,Parish,Ministry\n"+row),2026));
  assert.throws(()=>parse(Buffer.from([0xff]),2026));
  assert.throws(()=>parse(bytes(header+'Maria,"unclosed'),2026));
  assert.throws(()=>parse(Buffer.alloc(2*1024*1024+1),2026));
  assert.throws(()=>parse(bytes(header+Array(3001).fill(row).join("\r\n")),2026));
  assert.throws(()=>parse(bytes(header+row),0));
});
test("accepts exactly 3000 rows and does not group them",()=>{
  assert.equal(parse(bytes(header+Array(3000).fill(row).join("\r\n")),2026).length,3000);
});
module.exports={load};
