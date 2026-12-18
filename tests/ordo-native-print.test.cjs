// Node 24+. These tests exercise the real document builder and mocked React print entry point.
const {test}=require("node:test"),assert=require("node:assert/strict"),fs=require("node:fs"),path=require("node:path"),ts=require("typescript");
const feed=require("../lib/ordo-feed.ts");
const root=path.join(__dirname,"..");
const load=(file,modules={})=>{
  const source=ts.transpileModule(fs.readFileSync(path.join(root,file),"utf8"),{compilerOptions:{module:ts.ModuleKind.CommonJS,target:ts.ScriptTarget.ES2022,jsx:ts.JsxEmit.ReactJSX}}).outputText;
  const mod={exports:{}};new Function("require","module","exports",source)(id=>{assert.ok(id in modules,id);return modules[id]},mod,mod.exports);return mod.exports;
};
const {createOrdoPrintDocument}=load("lib/ordo-print-document.ts",{"./ordo-feed":feed});
const fixture=(language,variant)=>({...feed.blankOrdoEntry("2026-12-20",language),variant,
  celebration:"Synthetic test",source:"Internal test",local_note:"  Test note\r\nEnd  ",first_reference:"Test 1",
  first_text:"  Pangunahing pagbasa\r\nEnglish line  ",psalm_reference:"Test 2",psalm_response:"Response\n",
  psalm_text:"Verse 1\nVerse 2",second_reference:"Test 3",second_text:"Second\nLine",
  gospel_reference:"Test 4",gospel_text:"Gospel\nText",acclamation_text:"Acclamation\nText",prayer_of_the_faithful:"Petition\nResponse"});
test("native print document uses exact selected date, language, variant, all passage strings and notices",()=>{
  for(const lang of ["en","tl"])for(const variant of ["day","vigil"]){
    const row=fixture(lang,variant),doc=createOrdoPrintDocument(row);
    assert.equal(doc.language,lang);assert.ok(doc.date.endsWith(" · "+row.celebration+" · "+variant));
    assert.deepEqual(doc.sections,feed.ordoSections(row));
    assert.deepEqual(doc.source,[(lang==="tl"?"Pinagmulan: ":"Source: ")+row.source,row.local_note]);
    assert.match(doc.notice,lang==="tl"?/Hindi pa ito opisyal/:/Not yet an officially/);
    assert.equal(doc.title,lang==="tl"?"Mga Pagbasa sa Misa":"Daily Mass Readings");
  }
});
test("long and multiline passages are passed through untruncated, not pre-paginated",()=>{
  const row={...fixture("en","day"),first_text:"Long narrative\n".repeat(1600)};
  const doc=createOrdoPrintDocument(row);
  assert.equal(doc.sections[0].text,row.first_text);
  assert.equal(doc.sections[0].text.length,row.first_text.length);
});
test("direct print button has no navigation, calls native print synchronously, renders a single document portal, and guards unready state",()=>{
  const jsx=(type,props,key)=>({type,props,key}),classSet=new Set(),cleanups=[];
  let prints=0,mounted=true;
  const previous={document:global.document,window:global.window};
  global.document={body:{classList:{add:x=>classSet.add(x),remove:x=>classSet.delete(x)}}};
  global.window={print:()=>{prints++}};
  try {
    const {OrdoNativePrintButton}=load("components/ordo-print-trigger.tsx",{
      react:{useState:()=>[mounted,()=>{}],useEffect:fn=>{const cleanup=fn();if(cleanup)cleanups.push(cleanup);}},
      "react-dom":{createPortal:(node,target)=>({node,target})},
      "react/jsx-runtime":{jsx,jsxs:jsx,Fragment:"fragment"},
      "@/components/phosphor-icons":{Printer:"printer"},
    });
    const doc=createOrdoPrintDocument(fixture("tl","vigil"));
    let result=OrdoNativePrintButton({document:doc}),[button,portal]=result.props.children;
    assert.equal(button.type,"button");assert.equal(button.props.disabled,false);
    assert.equal(portal.target,global.document.body);assert.equal(portal.node.type,"article");
    assert.equal(portal.node.props.lang,"tl");assert.ok(classSet.has("ordo-native-ready"));
    assert.equal(portal.node.props.children[1].length,doc.sections.length);
    button.props.onClick();assert.equal(prints,1);
    cleanups.forEach(fn=>fn());assert.ok(!classSet.has("ordo-native-ready"));
    mounted=false;result=OrdoNativePrintButton({document:doc});[button,portal]=result.props.children;
    assert.equal(button.props.disabled,true);assert.equal(portal,false);button.props.onClick();assert.equal(prints,1);
  } finally {global.document=previous.document;global.window=previous.window;}
});
test("native print stylesheet delegates page size/margins and does not constrain sheet height",()=>{
  const css=fs.readFileSync(path.join(root,"app/ordo/print/print.css"),"utf8");
  const calendar=fs.readFileSync(path.join(root,"components/ordo-calendar.tsx"),"utf8");
  assert.match(css,/@page\s*\{\s*size:auto\s*;/);
  assert.doesNotMatch(css,/@page\s*\{[^}]*margin:/);
  assert.match(css,/@page ordo-native\s*\{\s*size:auto; margin:revert;/);
  assert.match(css,/body\.ordo-native-ready\s*\{\s*page:ordo-native/);
  assert.match(css,/body\.ordo-native-ready \.ordo-native-header \{ display:block!important;/);
  assert.doesNotMatch(css,/overflow:hidden|ordo-ap-sheet|page:ordo-sheet|height:var\(--ph/);
  assert.match(css,/white-space:pre-wrap/);assert.match(css,/widows:3; orphans:3/);
  assert.match(css,/break-after:avoid/);assert.match(calendar,/<OrdoNativePrintButton document=\{createOrdoPrintDocument\(entry\)\}/);
  assert.doesNotMatch(calendar,/href=\{"\/ordo\/print\?/);
});

// Static contract paired with the private preview's executable DOM save integration test.
test("admin save does not depend on native confirm; validated batch and busy guard remain",()=>{
  const source=fs.readFileSync(path.join(root,"app/admin/ordo/page.tsx"),"utf8");
  assert.doesNotMatch(source,/\b(?:window\.)?confirm\s*\(/);
  assert.match(source,/if\(operation\.current\|\|!rows\.length\|\|issues\.length\)return/);
  assert.match(source,/fetch\("\/api\/admin\/ordo",\{method:"POST"/);
  assert.match(source,/aria-describedby="ordo-save-help"/);
  assert.match(source,/Other entries stay unchanged/);
  assert.match(source,/Saving the Ordo feed/);
});
