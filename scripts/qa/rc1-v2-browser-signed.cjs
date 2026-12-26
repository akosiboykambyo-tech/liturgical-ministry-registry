// Real Chromium + GoTrue signed sessions + actual local application/REST writes.
// No intercepted success responses, no hosted service credentials.
// Invoked only after the exact disposable three-account transfer fixture.
"use strict";
const assert=require("node:assert/strict");
const {randomUUID}=require("node:crypto");
const HOST="http://127.0.0.1:3499";
const ADD="/admin/members/add";
const IMPORT="/admin/import?tab=import";
const wait=45000;
async function runBrowserAcceptance({env,sql,roles}){
 assert.equal(process.env.CI,"true");
 assert.match(env.API_URL,/^http:\/\/127\.0\.0\.1:\d+$/);
 assert.equal(sql("select marker from registry_private.v2_disposable_fixture"),"synthetic-rc1-v2");
 assert.ok(process.env.RC1_PLAYWRIGHT_MODULE);
 const {chromium}=require(process.env.RC1_PLAYWRIGHT_MODULE);
 const browser=await chromium.launch({channel:"chrome",headless:true,args:["--no-sandbox"]});
 const contexts=[];
 const count=(table)=>Number(sql("select count(*) from "+table));
 const memberCount=()=>count("public.members");
 const caseCount=()=>count("registry_private.identity_review_cases");
 const unsafeRequests=[];
 async function open(user,viewport={width:1280,height:850}){
  const context=await browser.newContext({viewport,reducedMotion:"reduce"});
  contexts.push(context);
  // The app uses the Supabase JS default storage key. Seed an actual session
  // obtained from local GoTrue, not a fabricated JWT or a mocked login result.
  if(user){
   const session=user.session;
   assert.equal(session.user.id,user.id);
   assert.equal(session.access_token,user.token);
   assert.ok(session.refresh_token);
   const jwt=JSON.parse(Buffer.from(session.access_token.split(".")[1],"base64url").toString("utf8"));
   assert.equal(jwt.sub,user.id);
   const storageKey="sb-"+new URL(env.API_URL).hostname.split(".")[0]+"-auth-token";
   await context.addInitScript(({origin,key,value})=>{
    if(location.origin===origin&&!localStorage.getItem(key))localStorage.setItem(key,JSON.stringify(value));
   },{origin:HOST,key:storageKey,value:{...session,expires_at:jwt.exp}});
  }
  // Refuse remote browser network requests. Local API requests always proceed
  // untouched; neither auth nor database writes are intercepted or synthesized.
  await context.route("**/*",route=>{
   const url=new URL(route.request().url());
   if(url.protocol==="http:"&&(url.origin===HOST||url.origin===env.API_URL))return route.continue();
   return route.abort("blockedbyclient");
  });
  context.on("request",req=>{
   const u=new URL(req.url());
   if(u.origin===env.API_URL && ["POST","PATCH","PUT","DELETE"].includes(req.method()) &&
     /^\/rest\/v1\/(members|member_ministries|duplicate_flags|import_batches|audit_logs)(\/|$)/.test(u.pathname))
    unsafeRequests.push(u.pathname);
  });
  return {context,page:await context.newPage()};
 }
 async function visit(page,path){
  await page.goto(HOST+path,{waitUntil:"domcontentloaded",timeout:wait});
 }
 async function heading(page,name){
  await page.getByRole("heading",{name,exact:true}).waitFor({state:"visible",timeout:wait});
 }
 async function fill(page,first,last){
  await page.locator("#firstName").fill(first);
  await page.locator("#lastName").fill(last);
  // The form deliberately keeps custom-parish mode after a successful save.
  // Open it only if needed; use the real visible label for the sr-only input.
  const custom=page.locator("#customParish");
  if(!(await custom.isVisible())) await page.getByRole("button",{name:"Custom",exact:true}).click();
  await custom.fill("San Bartolome Parish");
  const ministry=page.getByRole("checkbox",{name:"Mother Butler Guild",exact:true});
  const ministryLabel=page.locator("label").filter({has:ministry});
  assert.equal(await ministryLabel.count(),1);
  if(!(await ministry.isChecked())) await ministryLabel.click();
  assert.equal(await ministry.isChecked(),true,"Visible ministry label must select the native checkbox");
  await page.getByRole("button",{name:"Save Member",exact:true}).click();
 }
 try{
  const before=memberCount(),casesBefore=caseCount();
  // Unauthenticated direct navigation must not mount protected children.
  const anonymous=await open(null);
  await visit(anonymous.page,ADD);
  await anonymous.page.waitForURL(HOST+"/admin",{timeout:wait});
  assert.equal(await anonymous.page.locator("#firstName").count(),0);
  await anonymous.context.close();
  // Each genuine JWT, including the three formerly authorized users, must
  // route only to its current workspace. No privileged page may be mounted.
  for(const [key,pattern] of [
   ["ordinary",/\/admin\/access-pending(?:\?|$)/],
   ["formerRegistry",/\/admin\/access-pending(?:\?|$)/],
   ["formerCowl",/\/admin\/access-pending(?:\?|$)/],
   ["formerCuria",/\/admin\/access-pending(?:\?|$)/],
   ["cowl",/\/financial-stewardship(?:\/|$)/],
   ["curia",/\/curia(?:\/|$)/]
  ]){
   const b=await open(roles[key]);
   await visit(b.page,ADD);
   await b.page.waitForURL(pattern,{timeout:wait});
   assert.equal(await b.page.locator("#firstName").count(),0,key+" Registry form rendered");
   await b.context.close();
  }
  assert.equal(memberCount(),before);
  assert.equal(caseCount(),casesBefore);
  console.log("PASS BROWSER ROLES: anonymous, ordinary, three former JWTs denied Registry; finance users routed only to own workspace");
  const desktop=await open(roles.registry);
  const page=desktop.page;
  await visit(page,"/admin/staff-access");
  await heading(page,"Staff and Access");
  for(const label of ["Registry Administrator","COWL Financial Steward — read-only","Curia Financial Steward — read-only"])
   await page.getByText(label,{exact:true}).waitFor({timeout:wait});
  assert.equal(await page.getByRole("button",{name:/invite|grant|revoke/i}).count(),0);
  await visit(page,ADD);
  await heading(page,"Add Member");
  const first="BrowserHarness",last="ChromiumIntake";
  await fill(page,first,last);
  await page.getByRole("status").filter({hasText:/Member created \(UID:/}).waitFor({timeout:wait});
  assert.equal(memberCount(),before+1);
  const memberId=sql("select id from public.members where first_name='BrowserHarness' and last_name='ChromiumIntake'");
  assert.match(memberId,/^[a-f0-9-]{36}$/i);
  assert.equal(sql("select status from public.member_ministries where member_id='"+memberId+"'"),"Pending Verification");
  await fill(page,first,last);
  await page.getByRole("status").filter({hasText:/Registration on hold: a similar name is already recorded/}).waitFor({timeout:wait});
  assert.equal(memberCount(),before+1);
  assert.equal(caseCount(),casesBefore+1);
  const reviewCase=sql("select id from registry_private.identity_review_cases where incoming_payload->>'first_name'='BrowserHarness' and incoming_payload->>'last_name'='ChromiumIntake'");
  assert.match(reviewCase,/^[a-f0-9-]{36}$/i);
  // Actual trusted CSV upload, explicit confirmation, durable source-row outcomes.
  await visit(page,IMPORT);
  await heading(page,"Trusted registration import");
  const csv="First Name,Last Name,Parish,Ministry\r\nBrowserHarness,ChromiumIntake,San Bartolome Parish,Mother Butler Guild\r\nDistinctBrowser,ManifestOrdinal,San Bartolome Parish,Mother Butler Guild\r\n";
  await page.getByLabel("CSV file",{exact:true}).setInputFiles({name:"synthetic-browser-intake.csv",mimeType:"text/csv",buffer:Buffer.from(csv)});
  await page.getByRole("button",{name:"Prepare trusted manifest",exact:true}).click();
  const confirmation=page.getByRole("checkbox",{name:/I understand this import creates Pending Verification/});
  await confirmation.waitFor({timeout:wait});
  const start=page.getByRole("button",{name:"Start or resume import",exact:true});
  assert.equal(await start.isEnabled(),false);
  await confirmation.check();
  await start.click();
  await page.getByRole("status").filter({hasText:/2 of 2 processed · 1 created · 1 review required · 0 rejected/}).waitFor({timeout:wait});
  assert.equal(memberCount(),before+2);
  assert.equal(caseCount(),casesBefore+2);
  await page.reload({waitUntil:"domcontentloaded"});
  await heading(page,"Trusted registration import");
  await page.getByRole("button",{name:/synthetic-browser-intake\.csv.*2\/2 processed.*completed/}).click();
  await page.getByRole("status").filter({hasText:/2 of 2 processed · 1 created · 1 review required · 0 rejected/}).waitFor({timeout:wait});
  assert.equal(await page.getByRole("button",{name:"Start or resume import",exact:true}).isEnabled(),false);
  await visit(page,"/admin/import?tab=pending");
  await heading(page,"Identity Review");
  await page.locator('[data-case="'+reviewCase+'"]').click();
  await page.getByText(/Submitted by you/).waitFor({timeout:wait});
  await page.getByLabel("Decision",{exact:true}).selectOption("different_person");
  await page.getByRole("group",{name:"Investigation record"}).waitFor({timeout:wait});
  assert.equal(await page.getByRole("button",{name:"Record decision",exact:true}).isEnabled(),false,"An incomplete investigation must not be submittable");
  assert.equal(memberCount(),before+2);
  assert.equal(caseCount(),casesBefore+2);
  console.log("PASS BROWSER INTAKE: real create, duplicate review, trusted manifest, explicit confirmation, durable outcomes after reload, incomplete investigation cannot be submitted");
  await desktop.context.close();
  const mobile=await open(roles.registry,{width:390,height:844});
  await visit(mobile.page,ADD);
  await heading(mobile.page,"Add Member");
  const opener=mobile.page.getByRole("button",{name:"Open navigation",exact:true});
  await opener.focus();
  await mobile.page.keyboard.press("Enter");
  const dialog=mobile.page.getByRole("dialog",{name:"Mobile admin sidebar"});
  await dialog.waitFor({timeout:wait});
  await mobile.page.waitForFunction(()=>document.activeElement?.id==="admin-mobile-close");
  await mobile.page.keyboard.press("Shift+Tab");
  assert.equal(await dialog.getByRole("button",{name:"Sign Out"}).evaluate(x=>x===document.activeElement),true);
  await mobile.page.keyboard.press("Tab");
  assert.equal(await mobile.page.locator("#admin-mobile-close").evaluate(x=>x===document.activeElement),true);
  await mobile.page.keyboard.press("Escape");
  await dialog.waitFor({state:"detached",timeout:wait});
  await mobile.page.waitForFunction(()=>document.activeElement?.getAttribute("aria-label")==="Open navigation");
  assert.equal(await mobile.page.locator("#firstName").isVisible(),true);
  // Verify real authenticated Registry write did not use a legacy direct table path.
  assert.deepEqual(unsafeRequests,[]);
  assert.equal(sql("select count(*) from registry_private.identity_write_permits"),"0");
  console.log("PASS BROWSER MOBILE: keyboard open, modal focus wrap, Escape close and focus restoration; no direct table writes or residual permits");
  return true;
 }finally{
  for(const context of contexts)await context.close().catch(()=>{});
  await browser.close();
 }
}
module.exports={runBrowserAcceptance};
