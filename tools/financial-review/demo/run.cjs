const {f,root,scope,now,issuer,curator,reviewer,remitter,ev,init,step,reg,draft,approve,res,issue,intent,obs,resolution,counted,review}=require('../tests/fs02-fixtures.cjs');
let s=init();const run=(cmd,actor)=>{s=step(s,cmd,actor);console.log(`${String(s.revision).padStart(2)}  ${cmd.kind.padEnd(21)} ${actor.id}`)};
console.log('SYNTHETIC LOCAL REVIEW — no paper printing, real staff, or financial records');
run(reg(),curator);run({kind:'assign',bookletId:'book1',custodian:'issuer',proof:ev('assign')},curator);run({kind:'acknowledge',bookletId:'book1',proof:ev('ack')},issuer);run(draft(),issuer);run(approve(s),curator);run(res(),issuer);run(issue(),issuer);run(intent(),issuer);run(obs({outcome:'uncertain',originalDelivered:false,duplicateRetained:false}),issuer);
try{f.receiptForRemittance(s,'SER:000104',remitter,now);throw Error('Expected hold')}catch(e){if(e.code!=='RECEIPT_NOT_RECONCILED')throw e;console.log('    Remittance correctly blocked during uncertainty.');}
run(resolution(),reviewer);console.log('    Remittance projection ready for synthetic amount:',f.formatPeso(f.receiptForRemittance(s,'SER:000104',remitter,now).amount));
s=counted(s,x=>x[1].status='missing');run(review({decision:'discrepancy'}),reviewer);run({kind:'resolve_count',countId:'count1',observations:s.counts[0].observations,note:'Synthetic missing unused serial verified',proof:ev('count-resolve')},reviewer);
console.log(JSON.stringify(f.registerView(s,issuer,scope,now),(_,v)=>typeof v==='bigint'?v.toString():v,2));
console.log('PASS — synthetic lifecycle; no real printer job dispatched.');
