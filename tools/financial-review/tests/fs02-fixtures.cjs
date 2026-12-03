const f = require('../dist');
const day='2026-12-03', now=Date.parse('2026-12-03T03:00:00Z'), institution='fixture-diocese', scope={institution,parish:'parish-a'}, scopeB={institution,parish:'parish-b'}, root={institution};
const actor=(id,cap,s=root)=>({id,verified:true,anonymous:false,grants:[{capability:cap,institution:s.institution,...(s.parish?{parish:s.parish}:{}),startsAt:0,expiresAt:null,revokedAt:null}]});
const ev=(id,s=scope)=>({id,sha256:require('node:crypto').createHash('sha256').update('SYNTHETIC:'+id).digest('hex'),source:'SYNTHETIC NOT ACTUAL EVIDENCE',date:day,scope:s,screened:true});
const issuer=actor('issuer','receipt_issue'), curator=actor('curator','receipt_stock'), reviewer=actor('reviewer','receipt_stock'), remitter=actor('remitter','remit');
function fact(id='1',s=scope,channel='otc',amount=500000n){const obligation=f.obligation({id:'obl-'+id,scope:s,sourceRevision:'r1',feeVersion:'fee1',quantity:100,rate:5000n});const claim={id:'claim-'+id,scope:s,obligationId:obligation.id,amount,channel,maker:'cashier',evidence:ev('claim-'+id,s)};const collection=f.postCollection({claim,obligation,proof:{reference:'funds-'+id,amount,channel,evidence:ev('funds-'+id,s),...(channel==='otc'?{}:{accountAuthority:'synthetic-account'})},actor:actor('verifier','verify_collection',s),now,date:day,existing:[],allocatedToObligation:0n}).collection;return {collection,obligation,parishName:'Fixture Parish '+s.parish,ministryId:'music',ministryName:'Ministry of Liturgical Music',serviceYear:2026,postedDate:day};}
function init(facts=[fact(),fact('2'),fact('3',scopeB)]){return f.initialReceiptState(institution,facts,[{id:'issuer',name:'Fixture Issuer'},{id:'issuer2',name:'Second Fixture Issuer'}]);}
const step=(s,c,a,key='key-'+(s.revision+1),revision=s.revision)=>f.executeReceipt(s,c,a,now,key,revision).state;
const reg=(p={})=>({kind:'register',bookletId:'book1',scope,series:'SER',first:'000104',last:'000108',proof:ev('book'),...p});
function assigned(){let s=step(init(),reg(),curator);s=step(s,{kind:'assign',bookletId:'book1',custodian:'issuer',proof:ev('assign')},curator);return step(s,{kind:'acknowledge',bookletId:'book1',proof:ev('ack')},issuer);}
const draft=(p={})=>({kind:'draft_calibration',version:'cal1',device:'LX310-fixture',layout:f.provisionalLayout(),...p});
const approve=(s,p={})=>({kind:'approve_calibration',version:'cal1',fingerprint:s.calibrations[0].fingerprint,device:'LX310-fixture',proof:ev('cal-proof',root),detachedStock:true,originalLegible:true,duplicateLegible:true,actualScale:true,...p});
function calibrated(s=assigned()){s=step(s,draft(),issuer);return step(s,approve(s),curator);}
const res=(p={})=>({kind:'reserve',bookletId:'book1',serial:'000104',collectionId:'col-claim-1',...p});
const issue=(p={})=>({kind:'issue',bookletId:'book1',serial:'000104',collectionId:'col-claim-1',receiptDate:day,version:'cal1',note:'Fixture only',...p});
function reserved(s=calibrated()){return step(s,res(),issuer);}
function issued(){return step(reserved(),issue(),issuer);}
const intent=(p={})=>({kind:'print_intent',receiptId:'SER:000104',intentId:'attempt1',device:'LX310-fixture',...p});
const obs=(p={})=>({kind:'print_observation',receiptId:'SER:000104',intentId:'attempt1',outcome:'confirmed',originalDelivered:true,duplicateRetained:true,proof:ev('observed'),...p});
const resolution=(p={})=>({kind:'resolve_print',receiptId:'SER:000104',intentId:'attempt1',outcome:'confirmed',originalDelivered:true,duplicateRetained:true,note:'Fixture inspection',proof:ev('resolve'),...p});
function uncertain(){return step(step(issued(),intent(),issuer),obs({outcome:'uncertain',originalDelivered:false,duplicateRetained:false}),issuer);}
function counted(s,alter){const observations=s.books[0].stock.map(x=>({serial:x.serial,status:x.status})); if(alter)alter(observations);return step(s,{kind:'count',bookletId:'book1',countId:'count1',observations,proof:ev('count')},issuer);}
const review=(p={})=>({kind:'review_count',countId:'count1',decision:'matched',note:'Fixture review',proof:ev('count-review'),...p});
module.exports={f,day,now,institution,scope,scopeB,root,actor,ev,issuer,curator,reviewer,remitter,fact,init,step,reg,assigned,draft,approve,calibrated,res,issue,reserved,issued,intent,obs,resolution,uncertain,counted,review};
