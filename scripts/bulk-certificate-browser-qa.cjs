// Browser-level acceptance against the actual built Member Records page.
// All records, credentials, templates, signatories and assets are synthetic.
// All non-read requests except intercepted synthetic auth are rejected.
const {chromium}=require("playwright");
const assert=require("node:assert/strict");
const fs=require("node:fs");
const path=require("node:path");
const {execFileSync}=require("node:child_process");
const {performance}=require("node:perf_hooks");
const base="http://127.0.0.1:3000",host="https://ci.invalid.supabase.co",out=path.resolve("bulk-certificate-qa-artifacts");
fs.mkdirSync(out,{recursive:true});
const font=fs.readFileSync(execFileSync("fc-match",["-f","%{file}","DejaVu Serif"],{encoding:"utf8"}).trim());
const user={id:"00000000-0000-4000-8000-000000000001",aud:"authenticated",role:"authenticated",email:"qa@example.invalid",app_metadata:{provider:"email",providers:["email"]},user_metadata:{display_name:"Synthetic QA"},created_at:"2026-01-01T00:00:00Z"};
const enc=v=>Buffer.from(JSON.stringify(v)).toString("base64url");
const expiry=Math.floor(Date.now()/1000)+7200;
const session={access_token:enc({alg:"HS256",typ:"JWT"})+"."+enc({sub:user.id,aud:"authenticated",role:"authenticated",exp:expiry})+".fixture",refresh_token:"fixture-only",expires_at:expiry,expires_in:7200,token_type:"bearer",user};
const A="Ministry of Lectors and Commentators",B="Ministry of Liturgical Music";
const url=host+"/storage/v1/object/public/certificate-templates/";
const stack='"BulkQASerif", Georgia, serif';
const today=new Intl.DateTimeFormat("en-CA",{timeZone:"Asia/Manila",year:"numeric",month:"2-digit",day:"2-digit"}).format(new Date());
const stamp="2026-01-01T00:00:00Z";
const template={paper_size:"letter",orientation:"landscape",canvas_width:776,canvas_height:600,template_url:url+"background.png",font_family:"Georgia, serif",recipient_font_family:stack,recipient_font_url:url+"recipient-fonts/test.ttf",recipient_font_name:"BulkQASerif",recipient_font_weight:"bold",recipient_font_size:28,recipient_text_case:"uppercase",liturgical_year:"2026",elements:[
 {id:"watermark",type:"text",text:"QA ONLY - NOT A VALID CERTIFICATE",x:388,y:60,width:650,height:45,font_family:"Georgia, serif",font_size:25,font_weight:"bold",color:"#890022",text_align:"center"},
 {id:"name",type:"member_name",x:388,y:160,width:520,height:70,font_family:stack,font_size:28,font_weight:"bold",text_case:"uppercase",color:"#103d9e",text_align:"center"},
 {id:"ministry",type:"ministry",x:388,y:225,width:600,height:40,font_size:20,font_weight:"bold",color:"#181818",text_align:"center"},
 {id:"uid",type:"uid",x:388,y:275,width:600,height:40,font_size:20,font_weight:"bold",color:"#181818",text_align:"center"},
 {id:"qr",type:"qr",x:650,y:440,width:125,height:125},
 {id:"sig",type:"signatory",signatory_id:"__dynamic_ministry_signatory__",x:275,y:440,width:330,height:130,font_size:20,font_weight:"bold",color:"#181818",text_align:"center"}
]};
const sigs=[A,B].map((m,i)=>({id:"sig-"+i,name:"Synthetic Signatory "+(i+1),title:"QA only",signature_url:url+"signature-"+i+".png",display_type:"dynamic",ministry:m,is_active:true,sort_order:i,position_x:0,position_y:0,width:150,alignment:"center",created_at:stamp,updated_at:stamp}));
function member(i,opts={}){
 const id="qa-member-"+String(i).padStart(3,"0"),uid="LMD-2026-QA00-ONLY-"+String(i).padStart(4,"0");
 const ministries=opts.ministries??[A];
 const row={id,uid:opts.uid??uid,first_name:"QA Recipient",last_name:String(i).padStart(3,"0"),parish:"Fixture Parish",ministries,service_year:2026,status:"Renewed",expiration_date:"2099-01-01",document_url:null,notes:null,archived_documents:[],created_at:stamp,updated_at:stamp};
 row.member_ministries=ministries.map((m,j)=>({id:id+"-"+j,member_id:id,ministry:m,status:opts.status??"Renewed",start_date:"2026-01-01",expiration_date:Object.hasOwn(opts,"expiration")?opts.expiration:"2099-01-01",renewal_date:null,document_url:null,document_uploaded_at:null,archived_documents:[],created_at:stamp,updated_at:stamp}));
 return row;
}
const results=[];
let data=[], designs=[], signatories=[], blockedAsset=null, assetReads=0, forbiddenWrites=[], assets={};
async function run(browser,name,fn){
 const context=await browser.newContext({viewport:{width:1440,height:1000},acceptDownloads:true,serviceWorkers:"block"});
 const page=await context.newPage();
 page.setDefaultTimeout(15000);
 await context.addInitScript(s=>{if(location.origin==="http://127.0.0.1:3000"&&!localStorage.getItem("sb-ci-auth-token"))localStorage.setItem("sb-ci-auth-token",JSON.stringify(s));},session);
 const headers={"access-control-allow-origin":"*","access-control-allow-headers":"*","access-control-allow-methods":"GET,POST,OPTIONS","access-control-expose-headers":"content-range","content-type":"application/json"};
 await context.route("**/*",async route=>{
  const req=route.request(),u=new URL(req.url()),p=u.pathname,method=req.method();
  const json=(value,status=200,extra={})=>route.fulfill({status,headers:{...headers,...extra},body:JSON.stringify(value)});
  if(method==="OPTIONS")return route.fulfill({status:204,headers});
  if(u.origin===host){
   if(p==="/auth/v1/user")return json(user);
   if(p==="/auth/v1/token")return json(session);
   if(p==="/rest/v1/rpc/registration_is_admin")return json(true);
   if(method!=="GET"&&method!=="HEAD"){forbiddenWrites.push(p);return json({message:"QA writes prohibited"},403);}
   if(p.startsWith("/storage/v1/object/public/certificate-templates/")){
    assetReads++;
    if(blockedAsset&&p.endsWith(blockedAsset))return route.fulfill({status:403,headers,body:"denied"});
    if(p.endsWith(".ttf"))return route.fulfill({status:200,headers:{...headers,"content-type":"font/ttf"},body:font});
    const name=p.split("/").pop();return assets[name]?route.fulfill({status:200,headers:{...headers,"content-type":"image/png"},body:assets[name]}):route.fulfill({status:404,headers,body:"not found"});
   }
   if(p==="/rest/v1/system_settings"){
    const key=u.searchParams.get("key")||"";
    if(key.startsWith("like.certificate_template"))return json(designs);
    if(key.startsWith("like.sig_layout"))return json([]);
    return json([]);
   }
   if(p==="/rest/v1/signatories")return json(signatories);
   if(p==="/rest/v1/members"){
    const select=u.searchParams.get("select");
    let rows=data.slice();
    const id=u.searchParams.get("id");
    if(id?.startsWith("in.(")){const requested=new Set(id.slice(4,-1).split(",").map(x=>x.replaceAll('"',"")));rows=rows.filter(x=>requested.has(x.id));}
    const ministry=u.searchParams.get("matched_memberships.ministry");
    if(ministry?.startsWith("in.(")){const ms=new Set(ministry.slice(4,-1).split(",").map(x=>x.replaceAll('"',"")));rows=rows.filter(x=>x.member_ministries.some(a=>ms.has(a.ministry)));}
    const total=rows.length,offset=Number(u.searchParams.get("offset")||0),limit=Number(u.searchParams.get("limit")||rows.length);
    rows=rows.slice(offset,offset+limit);
    if(select==="uid")rows=rows.map(x=>({uid:x.uid}));
    if(select==="id"||select?.startsWith("id,matched_memberships"))rows=rows.map(x=>({id:x.id}));
    return json(rows,200,{"content-range":total?offset+"-"+(offset+rows.length-1)+"/"+total:"*/0"});
   }
   return json([]);
  }
  if(u.origin!==base)return route.abort();
  if(p==="/api/financial-stewardship/access")return json({home:null,access:{cowl:[],curia:[]}});
  if(!["GET","HEAD"].includes(method)){forbiddenWrites.push(p);return json({error:"QA writes prohibited"},403);}
  return route.continue();
 });
 try{
   const evidence=await fn(page,context);
   assert.deepEqual(forbiddenWrites,[],"bulk print must never mutate records or allocate issuance");
   results.push({name,result:"PASS",evidence});
 }catch(e){results.push({name,result:"FAIL",error:String(e),stack:e.stack});await page.screenshot({path:path.join(out,"FAIL-"+name.replace(/\W+/g,"-")+".png")}).catch(()=>{});}
 finally{await context.close();}
}
function reset(rows,geometry={}){
 data=rows;designs=[{key:"certificate_template_qa",is_default:true,value:{...structuredClone(template),...geometry}}];signatories=structuredClone(sigs);blockedAsset=null;assetReads=0;forbiddenWrites=[];
}
async function selectAll(page,ministries=[A]){
 await page.goto(base+"/admin/members");
 await page.getByRole("heading",{name:"Member Records",exact:true}).waitFor();
 await page.getByRole("combobox",{name:"All Ministries",exact:true}).click();
 for(const m of ministries)await page.getByRole("option",{name:m,exact:true}).click();
 await page.keyboard.press("Escape");
 await page.getByRole("checkbox",{name:"Select all on page"}).check();
 const all=page.getByRole("button",{name:/Select all \d+ matching members/});
 if(data.length>20)await all.click();
 const trigger=page.getByRole("button",{name:"Generate certificates PDF for selected ministries"});
 await trigger.click();
 const dialog=page.getByRole("dialog",{name:"Print Certificates"});
 await dialog.getByText("Certificates ready to print",{exact:true}).waitFor();
 return dialog;
}
async function download(page,dialog,button,filename){
 const start=performance.now();
 const downloadEvent=page.waitForEvent("download",{timeout:180000});
 await dialog.getByRole("button",{name:button,exact:true}).click();
 const exportError=dialog.getByRole("alert").waitFor({state:"visible",timeout:180000}).then(async()=>{throw Error("Export error: "+await dialog.getByRole("alert").first().innerText());});
 const event=await Promise.race([downloadEvent,exportError]);
 const file=path.join(out,filename);
 await event.saveAs(file);
 return {file,filename:event.suggestedFilename(),seconds:Number(((performance.now()-start)/1000).toFixed(2)),bytes:fs.statSync(file).size};
}
function pdfInfo(file,pages,w,h){
 const info=execFileSync("pdfinfo",[file],{encoding:"utf8"});
 assert.equal(Number(info.match(/Pages:\s+(\d+)/)[1]),pages);
 const m=info.match(/Page size:\s+([\d.]+) x ([\d.]+) pts/);
 assert.ok(Math.abs(+m[1]-w*72/25.4)<0.8&&Math.abs(+m[2]-h*72/25.4)<0.8,info);
 return {pages,widthPt:+m[1],heightPt:+m[2]};
}
function samplePage(file,n,expected,signatoryIndex){
 const output=file.replace(/\.pdf$/,"-page-"+n);
 execFileSync("pdftoppm",["-f",String(n),"-l",String(n),"-r","120","-singlefile","-png",file,output]);
 const qr=execFileSync("zbarimg",["--quiet","--raw",output+".png"],{encoding:"utf8",stdio:["ignore","pipe","pipe"]}).trim();
 assert.equal(qr,base+"/verify?uid="+encodeURIComponent(expected));
 return {page:n,qrVerified:true,signatoryIndex,image:output+".png"};
}
async function checkPixels(page,image,signatoryIndex){
 const png="data:image/png;base64,"+fs.readFileSync(image).toString("base64");
 const ink=await page.evaluate(async src=>{
  const img=new Image();img.src=src;await img.decode();const c=document.createElement("canvas");c.width=img.width;c.height=img.height;
  const ctx=c.getContext("2d");ctx.drawImage(img,0,0);const rgba=ctx.getImageData(0,0,c.width,c.height).data;
  let blue=0,green=0,purple=0;
  for(let i=0;i<rgba.length;i+=4){const r=rgba[i],g=rgba[i+1],b=rgba[i+2];if(b>r+35&&b>g+30&&b>90)blue++;if(g>r+55&&g>b+45&&g>100)green++;if(r>g+45&&b>g+45&&b>100)purple++;}
  return {blue,green,purple};
 },png);
 assert.ok(ink.blue>100,"recipient ink missing");
 assert.ok((signatoryIndex===0?ink.green:ink.purple)>80,"correct signature artwork missing");
 assert.ok((signatoryIndex===0?ink.purple:ink.green)<80,"wrong ministry signature rendered");
 return ink;
}
(async()=>{
 const browser=await chromium.launch({headless:true,args:["--enable-precise-memory-info"]});
 try{
  // Non-official artwork and signature swatches are generated in memory, never uploaded.
  const p=await browser.newPage();
  const encoded=await p.evaluate(()=>{
   const result={};const canvas=document.createElement("canvas");
   canvas.width=1552;canvas.height=1200;const ctx=canvas.getContext("2d");
   const g=ctx.createLinearGradient(0,0,1552,1200);g.addColorStop(0,"#ffffff");g.addColorStop(1,"#f4efe6");ctx.fillStyle=g;ctx.fillRect(0,0,1552,1200);ctx.strokeStyle="#890022";ctx.lineWidth=12;ctx.strokeRect(20,20,1512,1160);
   result["background.png"]=canvas.toDataURL().split(",")[1];
   for(const [i,color] of [[0,"#13b554"],[1,"#a52db8"]]){canvas.width=260;canvas.height=80;const x=canvas.getContext("2d");x.strokeStyle=color;x.lineWidth=13;x.beginPath();x.moveTo(20,65);x.lineTo(70,12);x.lineTo(130,60);x.lineTo(240,15);x.stroke();result["signature-"+i+".png"]=canvas.toDataURL().split(",")[1];}
   return result;
  });await p.close();assets=Object.fromEntries(Object.entries(encoded).map(([k,v])=>[k,Buffer.from(v,"base64")]));
  await run(browser,"eligibility, ministry filter, actual PDF QR and signature",async(page)=>{
   reset([member(1,{ministries:[A,B]}),member(2,{expiration:today}),member(3,{expiration:null}),member(4,{expiration:"2026-02-30"}),member(5,{status:"Inactive"}),member(6,{status:"Pending Verification"}),member(7,{expiration:"2000-01-01"}),member(8,{uid:"PENDING"})]);
   const d=await selectAll(page);
   assert.equal(await d.locator("section").first().getByRole("listitem").count(),2);
   assert.equal(await d.locator("section").last().getByRole("listitem").count(),6);
   await page.screenshot({path:path.join(out,"eligibility.png")});
   const a=await download(page,d,"Generate Print-Ready PDF","eligibility.pdf");
   const geom=pdfInfo(a.file,2,279.4,215.9);
   const s1=samplePage(a.file,1,data[0].uid,0),s2=samplePage(a.file,2,data[1].uid,0);
   const ink1=await checkPixels(page,s1.image,0),ink2=await checkPixels(page,s2.image,0);
   assert.notDeepEqual(fs.readFileSync(s1.image),fs.readFileSync(s2.image));
   return {...a,...geom,qrPages:[s1.page,s2.page],ink1,ink2,excluded:6};
  });
  await run(browser,"two ministries produce two pages with distinct dynamic signatories",async(page)=>{
   reset([member(1,{ministries:[A,B]})]);
   const d=await selectAll(page,[A,B]);
   const a=await download(page,d,"Generate Print-Ready PDF","two-ministries.pdf");
   pdfInfo(a.file,2,279.4,215.9);
   const one=samplePage(a.file,1,data[0].uid,0),two=samplePage(a.file,2,data[0].uid,1);
   return {pages:2,first:await checkPixels(page,one.image,0),second:await checkPixels(page,two.image,1)};
  });
  await run(browser,"101 selected across pages, bounded 100+1 PDFs and performance",async(page,context)=>{
   reset(Array.from({length:101},(_,i)=>member(i+1)));
   const d=await selectAll(page);
   await d.getByText("0 of 2 parts generated.",{exact:true}).waitFor();
   const cdp=await context.newCDPSession(page);
   await cdp.send("Performance.enable");
   const before=await cdp.send("Performance.getMetrics");
   const start=performance.now();let peak=0;
   const sampler=setInterval(()=>{void cdp.send("Performance.getMetrics").then(v=>{peak=Math.max(peak,v.metrics.find(m=>m.name==="JSHeapUsedSize")?.value||0)}).catch(()=>{});},250);
   let a,b;
   try{
    a=await download(page,d,"Generate part 1 of 2","part-001.pdf");
    await d.getByText("1 of 2 parts generated.",{exact:true}).waitFor();
    b=await download(page,d,"Generate part 2 of 2","part-002.pdf");
    await d.getByText("All 2 PDF part(s) generated. Confirm your downloads before closing.",{exact:true}).waitFor();
   }finally{clearInterval(sampler);}
   const seconds=(performance.now()-start)/1000;
   assert.match(a.filename,/-part-001-of-002\.pdf$/);assert.match(b.filename,/-part-002-of-002\.pdf$/);
   pdfInfo(a.file,100,279.4,215.9);pdfInfo(b.file,1,279.4,215.9);
   assert.ok(seconds<180,"bulk performance exceeds 180s proposed CI budget");
   assert.ok(a.bytes<150*1024*1024,"100-page file exceeds 150 MiB proposed CI budget");
   const baseline=before.metrics.find(m=>m.name==="JSHeapUsedSize")?.value||0;
   assert.ok(peak<1024*1024*1024,"sampled JS heap exceeds 1 GiB");
   const samples=[];for(const [file,n,index] of [[a.file,1,0],[a.file,50,49],[a.file,100,99],[b.file,1,100]]){const s=samplePage(file,n,data[index].uid,0);samples.push({part:file===a.file?1:2,page:n,ink:await checkPixels(page,s.image,0)});}
   await page.screenshot({path:path.join(out,"multipart-complete.png")});
   return {totalPages:101,first:a,second:b,totalSeconds:Number(seconds.toFixed(2)),baselineJSHeapMiB:Math.round(baseline/1048576),peakSampledJSHeapMiB:Math.round(peak/1048576),assetReads,samples};
  });
  await run(browser,"changed eligibility before rendering requires fresh review",async(page)=>{
   reset([member(1),member(2)]);
   const d=await selectAll(page);
   data[1].member_ministries[0].expiration_date=null;
   let downloads=0;page.on("download",()=>downloads++);
   await d.getByRole("button",{name:"Generate Print-Ready PDF",exact:true}).click();
   await d.getByRole("alert").filter({hasText:"changed since preview"}).waitFor();
   assert.equal(downloads,0);assert.equal(await d.locator("section").first().getByRole("listitem").count(),1);
   const a=await download(page,d,"Generate Print-Ready PDF","revalidated.pdf");
   pdfInfo(a.file,1,279.4,215.9);
   return {downloadsAfterReview:1};
  });
  await run(browser,"changed plan between parts blocks further export",async(page)=>{
   reset(Array.from({length:101},(_,i)=>member(i+1)));
   const d=await selectAll(page);
   await download(page,d,"Generate part 1 of 2","stale-part-001.pdf");
   data[100].member_ministries[0].status="Inactive";
   let downloads=0;page.on("download",()=>downloads++);
   await d.getByRole("button",{name:"Generate part 2 of 2",exact:true}).click();
   await d.getByRole("alert").filter({hasText:"No remaining part will be generated"}).waitFor();
   assert.equal(downloads,0);assert.ok(await d.getByRole("button",{name:"Generate part 2 of 2",exact:true}).isDisabled());
   return {stalePartBlocked:true};
  });
  await run(browser,"missing or ambiguous signing artwork aborts without partial PDF",async(page)=>{
   reset([member(1),member(2,{ministries:[B]})]);signatories=signatories.filter(x=>x.ministry!==B);
   const d=await selectAll(page,[A,B]);let downloads=0;page.on("download",()=>downloads++);
   await d.getByRole("button",{name:"Generate Print-Ready PDF",exact:true}).click();
   await d.getByRole("alert").filter({hasText:"signatory is missing"}).waitFor();
   assert.equal(downloads,0);
   return {partialFile:false};
  });
  await run(browser,"denied signature fetch fails closed",async(page)=>{
   reset([member(1)]);blockedAsset="signature-0.png";
   const d=await selectAll(page);let downloads=0;page.on("download",()=>downloads++);
   await d.getByRole("button",{name:"Generate Print-Ready PDF",exact:true}).click();
   await d.getByRole("alert").filter({hasText:"signature image could not be loaded"}).waitFor();
   assert.equal(downloads,0);
   return {partialFile:false};
  });
  await run(browser,"legacy deleted signatory slot warns without changing the template",async(page)=>{
   reset([member(1)]);
   designs[0].value.elements.push({id:"legacy-deleted",type:"signatory",signatory_id:"deleted-legacy",x:100,y:500,width:100,height:50,visible:true});
   const d=await selectAll(page);
   await d.getByRole("note").filter({hasText:"1 obsolete, unassigned or inactive signatory slot"}).waitFor();
   const a=await download(page,d,"Generate Print-Ready PDF","legacy-compatible.pdf");
   pdfInfo(a.file,1,279.4,215.9);
   const sample=samplePage(a.file,1,data[0].uid,0);
   return {legacyWarning:true,ink:await checkPixels(page,sample.image,0)};
  });
  await run(browser,"no valid assignments disables export",async(page)=>{
   reset([member(1,{expiration:null}),member(2,{status:"Pending Verification"})]);
   const d=await selectAll(page);
   assert.ok(await d.getByRole("button",{name:"Generate Print-Ready PDF",exact:true}).isDisabled());
   return {excluded:2};
  });
 }finally{await browser.close();fs.writeFileSync(path.join(out,"results.json"),JSON.stringify(results,null,2));console.log(JSON.stringify(results,null,2));}
 assert.equal(results.length,9);assert.ok(results.every(r=>r.result==="PASS"),"Bulk acceptance failed");
})().catch(e=>{console.error(e);process.exitCode=1;});
