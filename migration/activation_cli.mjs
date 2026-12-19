// Private offline review only. Never accepts a token, network endpoint or database path.
import {readFileSync,writeFileSync} from 'node:fs';
import {activationTemplate,prepareActivation} from './activation.mjs';
import {preparePreflight,assess} from './preflight.mjs';
const load=p=>JSON.parse(readFileSync(p,'utf8').replace(/^\uFEFF/,''));
const save=(p,x)=>writeFileSync(p,JSON.stringify(x,null,2)+'\n',{flag:'wx',mode:0o600});
try{const [mode,inputPath,out,reviewPath,...extra]=process.argv.slice(2);if(!inputPath||!out||extra.length||!((mode==='template'&&!reviewPath)||(mode==='assess'&&reviewPath)))throw Error('USAGE');const input=load(inputPath);
 if(mode==='template'){const t=activationTemplate(input);save(out,{...t,entries:t.items.map(x=>({key:x.key,action:null,reason:'',sourceKey:null}))});console.log('PRIVATE_ACTIVATION_TEMPLATE_SAVED');}
 else{const p=prepareActivation(input,load(reviewPath)),pre=assess(preparePreflight(input),{d1Quota:input.d1Quota,evidence:input.evidence});const report={version:1,status:'BLOCKED_NO_LIVE_ACTIVATION',activationPlanSha256:p.planSha256,bindingSha256:p.bindingSha256,projection:{proposed:p.projections.length,historical:p.history.length,pendingLinks:p.links.length,unresolved:p.unresolved.length},preflight:pre,release:{runtimeSchema:'NOT_IMPLEMENTED',actualCopiesAndRestore:'NOT_RUN',ownerApproval:'NOT_OBTAINED_BY_TOOL',liveWrites:'DISABLED'}};save(out,report);console.log(JSON.stringify(report,null,2));process.exitCode=2;}
}catch(e){console.error('ACTIVATION_STOP: '+(/^[A-Z0-9_]+$/.test(e.message)?e.message:'PRIVATE_ACTIVATION_ERROR'));process.exitCode=2;}
