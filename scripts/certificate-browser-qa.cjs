// Actual built app; synthetic local session, storage and API responses only.
// No connection to a real Supabase project, no production writes or credentials.
const { chromium } = require("playwright");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const { execFileSync } = require("node:child_process");
const base = "http://127.0.0.1:3000", out = path.resolve("certificate-qa-artifacts");
fs.mkdirSync(out,{recursive:true});
const font = fs.readFileSync(execFileSync("fc-match",["-f","%{file}","DejaVu Serif"],{encoding:"utf8"}).trim());
const host = "https://ci.invalid.supabase.co";
const headers = {"access-control-allow-origin":"*","access-control-allow-headers":"*","access-control-allow-methods":"GET,POST,PATCH,DELETE,OPTIONS","content-type":"application/json"};
const user = { id:"00000000-0000-4000-8000-000000000001", aud:"authenticated",role:"authenticated", email:"qa@example.invalid",app_metadata:{provider:"email",providers:["email"]},user_metadata:{display_name:"Synthetic QA"},created_at:"2026-01-01T00:00:00Z" };
const enc = v => Buffer.from(JSON.stringify(v)).toString("base64url");
const expiry = Math.floor(Date.now()/1000)+7200;
const session = {access_token:enc({alg:"HS256",typ:"JWT"})+"."+enc({sub:user.id,aud:"authenticated",role:"authenticated",exp:expiry})+".fixture",refresh_token:"fixture-only",expires_at:expiry,expires_in:7200,token_type:"bearer",user};
const ministry="Ministry of Lectors and Commentators";
const sample="María Gabriela de los Santos Villanueva";
const first="María Gabriela", last="de los Santos Villanueva";
const uid="LMD-2026-QA00-ONLY-0001";
const fontColor="#103d9e";
const nameElement={id:"recipient",type:"member_name",x:300,y:200,width:260,height:105,font_family:"Georgia, serif",font_size:30,font_weight:"normal",font_style:"normal",text_align:"center",color:fontColor,z_index:1};
const initial={template_url:null,canvas_width:600,canvas_height:850,paper_size:"a4",orientation:"portrait",font_family:"Georgia, serif",recipient_font_family:"Georgia, serif",recipient_font_size:30,recipient_font_weight:"normal",recipient_font_color:fontColor,recipient_text_case:"normal",liturgical_year:"2026",elements:[nameElement,{id:"uid",type:"uid",x:300,y:310,width:500,height:30,font_size:15,color:"#111111",text_align:"center",z_index:2}]};
const rows=new Map([["certificate_template_qa-alpha",{key:"certificate_template_qa-alpha",is_default:true,value:structuredClone(initial)}],["certificate_template_qa-beta",{key:"certificate_template_qa-beta",is_default:false,value:{...structuredClone(initial),recipient_font_size:21,elements:initial.elements.map(e=>({...e,font_size:e.type==="member_name"?21:e.font_size}))}}]]);
let published=structuredClone(initial), issuance=0, fontAccess="ok", fontRequests=0, uploadRequests=0;
const results=[];
const previews=new Map();
const nameOf = n=>n.replace(/[^a-z0-9]+/gi,"-");
function checkPdf(file,w,h,tolerance=0.8) {
  const info=execFileSync("pdfinfo",[file],{encoding:"utf8"});
  assert.match(info,/Pages:\s+1\b/);
  const m=info.match(/Page size:\s+([\d.]+) x ([\d.]+) pts/);
  assert.ok(m,info);
  assert.ok(Math.abs(Number(m[1])-w*72/25.4)<=tolerance,info);
  assert.ok(Math.abs(Number(m[2])-h*72/25.4)<=tolerance,info);
  execFileSync("pdftoppm",["-r","96","-singlefile","-png",file,file.replace(/\.pdf$/,"")]);
  return {widthPt:Number(m[1]),heightPt:Number(m[2])};
}
const paper=[["a4","portrait",210,297],["a4","landscape",297,210],["letter","portrait",215.9,279.4],["letter","landscape",279.4,215.9]];
(async()=>{
 const browser=await chromium.launch({headless:true});
 try {
  const context=await browser.newContext({viewport:{width:1440,height:1000},acceptDownloads:true,serviceWorkers:"block"});
  await context.addInitScript(({session})=>{
   if(location.origin==="http://127.0.0.1:3000"&&!localStorage.getItem("sb-ci-auth-token")) localStorage.setItem("sb-ci-auth-token",JSON.stringify(session));
   const original=window.open;
   window.open=function(...args){const p=original.apply(window,args);if(p)p.print=()=>{p.document.documentElement.dataset.qaPrinted="true";};return p;};
  },{session});
  await context.route("**/*",async route=>{
   const req=route.request(),u=new URL(req.url()),p=u.pathname,method=req.method();
   const json=(data,status=200)=>route.fulfill({status,headers,body:JSON.stringify(data)});
   if(method==="OPTIONS")return route.fulfill({status:204,headers});
   if(u.origin===host){
    if(p==="/auth/v1/user")return json(user);
    if(p==="/auth/v1/token")return json(session);
    if(p==="/rest/v1/rpc/registration_is_admin")return json(true);
    if(p.startsWith("/storage/v1/object/public/certificate-templates/")){
      if(p.includes("recipient-fonts/")){fontRequests++;return fontAccess==="ok"?route.fulfill({status:200,headers:{...headers,"content-type":"font/ttf"},body:font}):route.fulfill({status:403,body:"denied"});}
      return route.fulfill({status:404,headers,body:"not found"});
    }
    if(p.startsWith("/storage/v1/object/certificate-templates/")&&method==="POST"){uploadRequests++;return json({Key:p.slice("/storage/v1/object/".length)});}
    if(p==="/rest/v1/signatories")return json([]);
    if(p==="/rest/v1/system_settings"){
      const key=u.searchParams.getAll("key").find(k=>k.startsWith("eq."))??u.searchParams.get("key");
      if(method==="GET"){
        if(key?.startsWith("like.sig_layout"))return json([]);
        if(key==="eq.public_maintenance")return json({value:{enabled:false}});
        if(!key?.startsWith("like.certificate_template")&&!key?.startsWith("eq.certificate_template"))return json({value:{enabled:false}});
        let list=[...rows.values()];
        if(key.startsWith("eq."))list=list.filter(r=>r.key===key.slice(3));
        if(u.searchParams.get("is_default")==="eq.true")list=list.filter(r=>r.is_default);
        if(u.searchParams.get("limit")==="1")list=list.slice(0,1);
        if(u.searchParams.get("select")==="key,is_default")list=list.map(({key,is_default})=>({key,is_default}));
        return json(list);
      }
      if(method==="PATCH"||method==="POST"){
        const body=req.postDataJSON(),k=key?.startsWith("eq.")?key.slice(3):body.key;
        assert.ok(k?.startsWith("certificate_template_qa-"),"fixture-only template writes");
        const previous=rows.get(k)||{};
        rows.set(k,{...previous,...body,key:k});return json({key:k});
      }
    }
    return json([],200);
   }
   if(u.origin!==base)return route.abort();
   if(p==="/api/financial-stewardship/access")return json({home:null,access:{cowl:[],curia:[]}});
   if(p==="/api/verify/certificate-design")return json({template:published,layouts:[]});
   if(p==="/api/verify"&&method==="POST"){
     const q=req.postDataJSON().query;
     const expired=q==="expired",byUid=q!== "name";
     return json({searchedByUid:byUid,results:[{id:"fixture-only",uid:byUid?uid:null,first_name:first,last_name:last,parish:"Fixture Parish",ministries:[ministry],member_ministries:[{id:"fixture-ministry",ministry,status:"Renewed",expiration_date:expired?"2000-01-01":"2099-01-01"}]}]});
   }
   if(p==="/api/certificates/issue"&&method==="POST"){
     assert.deepEqual(req.postDataJSON(),{registryId:uid,memberMinistryId:"fixture-ministry"});
     issuance++;return json({issuanceNumber:issuance});
   }
   if(!["GET","HEAD"].includes(method))return route.abort();
   return route.continue();
  });
  const page=await context.newPage();
  const run=async(name,fn)=>{try{const evidence=await fn();results.push({name,result:"PASS",evidence});}catch(e){results.push({name,result:"FAIL",error:String(e)});await page.screenshot({path:path.join(out,"FAIL-"+nameOf(name)+".png")}).catch(()=>{});}};
  const admin=async()=>{await page.goto(base+"/admin/certificates");await page.getByText("Visual Canvas",{exact:true}).waitFor({timeout:20000});};
  const preview=page.locator('[data-recipient-preview="true"]').first();
  async function ink() {
    await preview.waitFor();
    return preview.evaluate(c=>{const d=c.getContext("2d").getImageData(0,0,c.width,c.height).data;let count=0,minX=c.width,minY=c.height,maxX=-1,maxY=-1;for(let i=0;i<d.length;i+=4){if(d[i+3]>128){const k=i/4,x=k%c.width,y=Math.floor(k/c.width);count++;minX=Math.min(minX,x);minY=Math.min(minY,y);maxX=Math.max(maxX,x);maxY=Math.max(maxY,y);}}return {count,minX,minY,maxX,maxY,w:c.width,h:c.height,data:c.toDataURL()};});
  }
  async function rendered() {for(let i=0;i<40;i++){const a=await ink();if(a.count>30)return a;await page.waitForTimeout(150);}throw Error("Recipient preview did not render");}
  async function compareRecipientInk(pdfFile, w, h, settings, mode) {
    const before=previews.get(mode);
    assert.ok(before,"missing designer evidence "+mode);
    const png="data:image/png;base64,"+fs.readFileSync(pdfFile.replace(/\.pdf$/,".png")).toString("base64");
    const e=settings.elements[0];
    const expected=await page.evaluate(async ({png,before,e,w,h,cw,ch})=>{
      const image=new Image();image.src=png;await image.decode();
      const c=document.createElement("canvas");c.width=image.width;c.height=image.height;
      const ctx=c.getContext("2d");ctx.drawImage(image,0,0);
      const rgba=ctx.getImageData(0,0,c.width,c.height).data;
      // The synthetic name is the only blue ink on the certificate.
      let x0=c.width,y0=c.height,x1=-1,y1=-1,count=0;
      for(let i=0;i<rgba.length;i+=4){const r=rgba[i],g=rgba[i+1],b=rgba[i+2];if(b>80&&b>r+35&&b>g+30){const k=i/4,x=k%c.width,y=Math.floor(k/c.width);x0=Math.min(x0,x);x1=Math.max(x1,x);y0=Math.min(y0,y);y1=Math.max(y1,y);count++;}}
      const ratio=Math.min(w/cw,h/ch),mx=(w-cw*ratio)/2,my=(h-ch*ratio)/2;
      const actual=[(x0/c.width*w-mx)/ratio-e.x+e.width/2,(y0/c.height*h-my)/ratio-e.y+e.height/2,(x1/c.width*w-mx)/ratio-e.x+e.width/2,(y1/c.height*h-my)/ratio-e.y+e.height/2];
      const target=[before.minX/before.w*e.width,before.minY/before.h*e.height,before.maxX/before.w*e.width,before.maxY/before.h*e.height];
      return {actual,target,count};
    },{png,before,e,w,h,cw:settings.canvas_width,ch:settings.canvas_height});
    assert.ok(expected.count>100,"blue recipient ink must be present");
    assert.ok(expected.actual.every((n,i)=>Math.abs(n-expected.target[i])<6),"designer/PDF ink geometry mismatch "+JSON.stringify(expected));
    return {actual:expected.actual,target:expected.target,pixels:expected.count};
  }
  async function openRecord(query) {
    await page.goto(base+"/verify?uid="+encodeURIComponent(query));
    await page.getByRole("button",{name:"View record"}).click({timeout:20000});
    await page.getByRole("dialog").waitFor();
  }
  await run("desktop editor, font upload, typography and independent template persistence",async()=>{
    await admin();
    const before=await rendered();
    const recipient=page.locator('input[type=file][accept=".ttf,.otf,.woff,.woff2"]').first();
    await recipient.setInputFiles({name:"DejaVuSerif.ttf",mimeType:"font/ttf",buffer:font});
    await page.getByText("Custom recipient font selected. Save the template to keep this choice.").waitFor();
    await page.waitForFunction(()=>[...document.fonts].some(f=>f.family.includes("RecipientCustom")&&f.status==="loaded"));
    assert.ok(uploadRequests>0&&fontRequests>0);
    let loaded=await rendered();assert.notEqual(loaded.data,before.data,"font must visibly change pixels");
    await page.getByLabel("Name size (px)").fill("32");
    await page.getByLabel("Recipient font weight").selectOption("bold");
    await page.getByLabel("Recipient name color",{exact:true}).fill(fontColor);
    await page.getByLabel("Preview recipient name").fill(sample);
    for(const mode of ["normal","uppercase","small-caps"]){
      await page.getByLabel("Recipient name capitalization").selectOption(mode);
      await page.waitForTimeout(400);
      const a=await rendered();
      assert.ok(a.minX>0&&a.minY>0&&a.maxX<a.w-1&&a.maxY<a.h-1,"recipient glyphs must fit without clipping");
      previews.set(mode,a);
      await preview.screenshot({path:path.join(out,"designer-"+mode+".png")});
    }
    assert.equal(new Set([...previews.values()].map(a=>a.data)).size,3,"case modes must visibly differ");
    await page.getByLabel("Paper size",{exact:true}).selectOption("letter");
    await page.getByLabel("Orientation",{exact:true}).selectOption("landscape");
    await page.getByRole("button",{name:"Save Template",exact:true}).click();
    await page.getByText("Template settings saved.").waitFor();
    const saved=rows.get("certificate_template_qa-alpha").value;
    assert.equal(saved.recipient_font_weight,"bold");assert.equal(saved.recipient_font_size,32);assert.equal(saved.recipient_text_case,"small-caps");
    assert.equal(saved.paper_size,"letter");assert.equal(saved.orientation,"landscape");
    assert.equal(saved.canvas_width,776);assert.equal(saved.canvas_height,600);
    assert.equal(saved.elements[0].x,300);assert.equal(saved.elements[0].y,200);assert.equal(saved.elements[0].width,260);
    assert.equal(rows.get("certificate_template_qa-beta").value.recipient_font_size,21);
    await admin();
    assert.equal(await page.getByLabel("Recipient name capitalization").inputValue(),"small-caps");
    assert.equal(await page.getByLabel("Recipient font weight").inputValue(),"bold");
    assert.equal(await page.getByLabel("Name size (px)").inputValue(),"32");
    assert.equal(await page.getByLabel("Paper size",{exact:true}).inputValue(),"letter");
    assert.equal(await page.getByLabel("Orientation",{exact:true}).inputValue(),"landscape");
    published=structuredClone(saved);
    await page.getByRole("button",{name:"Edit",exact:true}).last().click();
    await page.waitForFunction(()=>document.querySelector('input[type=number][min="8"][max="120"]')?.value==="21");
    assert.equal(await page.getByLabel("Name size (px)").inputValue(),"21");
    await page.getByRole("button",{name:"Edit",exact:true}).first().click();
    await page.waitForFunction(()=>document.querySelector('input[type=number][min="8"][max="120"]')?.value==="32");
    await page.screenshot({path:path.join(out,"designer-reopened.png"),fullPage:true});
    return {fontRequests,uploadRequests,storedCoordinates:[saved.elements[0].x,saved.elements[0].y],independentTemplate:true};
  });
  await run("desktop-only gates at narrow and touch-only viewports",async()=>{
    await page.setViewportSize({width:800,height:900});await page.goto(base+"/admin/certificates");
    await page.getByText("Desktop access required",{exact:true}).waitFor();
    await page.screenshot({path:path.join(out,"narrow-gate.png")});
    const touch=await context.newPage();await touch.setViewportSize({width:1440,height:1000});
    await touch.addInitScript(()=>{const native=window.matchMedia.bind(window);window.matchMedia=q=>q==="(pointer: fine)"?{matches:false,media:q,addEventListener(){},removeEventListener(){}}:native(q);});
    await touch.goto(base+"/admin/certificates");await touch.getByText("Desktop access required",{exact:true}).waitFor();
    await touch.screenshot({path:path.join(out,"touch-gate.png")});await touch.close();
    await page.setViewportSize({width:1440,height:1000});
  });
  await run("name lookup and expired assignment cannot issue",async()=>{
    const initialCount=issuance;
    await openRecord("name");assert.equal(await page.getByRole("button",{name:/Download certificate/}).count(),0);
    await openRecord("expired");assert.equal(await page.getByRole("button",{name:/Download certificate/}).count(),0);
    assert.equal(issuance,initialCount);
  });
  for(const [paperSize,orientation,w,h] of paper){
    await run("PDF and print "+paperSize+" "+orientation,async()=>{
      published={...published,paper_size:paperSize,orientation,canvas_width:orientation==="portrait"?600:(paperSize==="a4"?850:776),canvas_height:orientation==="portrait"?(paperSize==="a4"?850:776):600};
      await openRecord(uid);
      const download=page.getByRole("button",{name:/Download certificate/});
      const next=issuance+1;
      const [event]=await Promise.all([page.waitForEvent("download"),download.click()]);
      assert.equal(event.suggestedFilename(),"certificate-"+uid+(next===1?"":"-R"+next)+".pdf");
      const filename=path.join(out,paperSize+"-"+orientation+".pdf");await event.saveAs(filename);
      const pdf=checkPdf(filename,w,h);
      const recipient=await compareRecipientInk(filename,w,h,published,"small-caps");
      const [popup]=await Promise.all([page.waitForEvent("popup"),page.getByRole("button",{name:/Print certificate/}).click()]);
      await popup.waitForFunction(()=>document.documentElement.dataset.qaPrinted==="true",{},{timeout:20000});
      assert.match(await popup.locator("style").textContent(),new RegExp("@page \\{ size: "+w+"mm "+h+"mm"));
      const printPath=path.join(out,paperSize+"-"+orientation+"-print.pdf");
      await popup.pdf({path:printPath,preferCSSPageSize:true,printBackground:true});
      const print=checkPdf(printPath,w,h,2);
      await popup.close();assert.equal(issuance,next+1);
      return {pdf,print,recipient,filename:event.suggestedFilename()};
    });
  }
  for(const mode of ["normal","uppercase"]){
    await run("PDF recipient typography "+mode,async()=>{
      published={...published,recipient_text_case:mode,elements:published.elements.map(e=>e.type==="member_name"?{...e,text_case:mode}:e)};
      await openRecord(uid);
      const [event]=await Promise.all([page.waitForEvent("download"),page.getByRole("button",{name:/Download certificate/}).click()]);
      const filename=path.join(out,"case-"+mode+".pdf");await event.saveAs(filename);
      checkPdf(filename,279.4,215.9);
      return await compareRecipientInk(filename,279.4,215.9,published,mode);
    });
  }
  await run("blocked uploaded font does not allocate issuance or export fallback",async()=>{
    assert.ok(published.recipient_font_url,"uploaded font fixture missing");
    fontAccess="deny";published={...published,recipient_font_name:"RecipientCustom-denied",recipient_font_family:'"RecipientCustom-denied", Georgia, serif',recipient_font_url:host+"/storage/v1/object/public/certificate-templates/recipient-fonts/denied.ttf",elements:published.elements.map(e=>e.type==="member_name"?{...e,font_family:'"RecipientCustom-denied", Georgia, serif'}:e)};
    await openRecord(uid);const count=issuance;
    await page.getByRole("button",{name:/Download certificate/}).click();
    await page.getByText(/uploaded recipient font could not be loaded/).first().waitFor({timeout:15000});
    assert.equal(issuance,count);
    fontAccess="ok";
  });
  await context.close();
 }finally{await browser.close();fs.writeFileSync(path.join(out,"results.json"),JSON.stringify(results,null,2));console.log(JSON.stringify(results,null,2));}
 assert.ok(results.length>=8&&results.every(r=>r.result==="PASS"),"Certificate acceptance failed");
})().catch(e=>{console.error(e);process.exitCode=1;});
