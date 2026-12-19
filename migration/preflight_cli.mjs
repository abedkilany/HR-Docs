// Owner-side, read-only. No live writes, builds, install, credentials in args or output.
import {readFileSync,writeFileSync} from 'node:fs';
import {preparePreflight,assess,readTarget,checkDestination,driveReadOnlyPreflight,d1ReadOnlyPreflight} from './preflight.mjs';
const load=p=>JSON.parse(readFileSync(p,'utf8').replace(/^\uFEFF/,''));
const save=(p,x)=>writeFileSync(p,JSON.stringify(x,null,2)+'\n',{flag:'wx',mode:0o600});
try{
 const [mode,inputPath,out,...extra]=process.argv.slice(2);if(!['probe','assess','live-read'].includes(mode)||!inputPath||!out||extra.length)throw Error('USAGE');const input=load(inputPath);
 const env=process.env;
 if(mode==='probe'){if(env.HR_P07_PREFLIGHT_READ!=='APPROVED_PRIVATE_READ')throw Error('READ_APPROVAL_REQUIRED');const p=await readTarget(d1ReadOnlyPreflight(input.identity,env.HR_P07_D1_READ_TOKEN));save(out,p);console.log('PRIVATE_TARGET_PROBE_SAVED');}
 else{const p=preparePreflight(input);let checks={};if(mode==='live-read'){if(env.HR_P07_PREFLIGHT_READ!=='APPROVED_PRIVATE_READ')throw Error('READ_APPROVAL_REQUIRED');checks.target=await readTarget(d1ReadOnlyPreflight(input.identity,env.HR_P07_D1_READ_TOKEN));for(const [role,token] of [['primary',env.HR_P07_PRIMARY_READ_TOKEN],['backup',env.HR_P07_BACKUP_READ_TOKEN]])checks[role]=await checkDestination(driveReadOnlyPreflight(token),p.binding.destinations[role],p.excludedIds);}
 const report=assess(p,{...checks,d1Quota:input.d1Quota,evidence:input.evidence});save(out,report);console.log(JSON.stringify(report,null,2));process.exitCode=2;}
}catch(e){console.error('PREFLIGHT_STOP: '+(/^[A-Z0-9_]+$/.test(e.message)?e.message:'PRIVATE_PREFLIGHT_ERROR'));process.exitCode=2;}
