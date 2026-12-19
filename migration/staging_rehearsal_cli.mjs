// Private owner-side tool. Real-source read requires separate explicit approval; never writes remote.
import {readFileSync} from 'node:fs';
import {integratedPlan,runIntegrated} from './staging_rehearsal.mjs';
import {googleReadOnly} from './attachment_google_readonly.mjs';
const load=p=>JSON.parse(readFileSync(p,'utf8').replace(/^\uFEFF/,''));
try{
 const [mode,f,s,q,r,t,d,flag,...extra]=process.argv.slice(2);
 if(!['plan','rehearse'].includes(mode)||![f,s,q,r,t].every(Boolean)||extra.length||(mode==='plan'&&(d||flag))||(mode==='rehearse'&&(!d||flag&&flag!=='--resume')))throw Error('USAGE');
 const input={first:load(f),second:load(s),probe:load(q),resume:load(r),timestamps:load(t)};
 if(mode==='plan'){const p=integratedPlan(input);console.log(JSON.stringify({mode:p.identity.mode,liveGate:'BLOCKED_NO_IMPORT',records:p.records.counts,files:p.files.summary},null,2));}
 else{if(process.env.HR_MIGRATION_ATTACHMENT_REHEARSAL!=='APPROVED_PRIVATE_READ')throw Error('PRIVATE_READ_APPROVAL_REQUIRED');const a=googleReadOnly(process.env.HR_MIGRATION_READONLY_TOKEN);console.log(JSON.stringify(await runIntegrated(input,{directory:d,adapter:a,resume:flag==='--resume'}),null,2));}
}catch(e){console.error('BLOCKED: '+(/^[A-Z0-9_]+$/.test(e.message)?e.message:'PRIVATE_REHEARSAL_ERROR'));process.exitCode=2;}
