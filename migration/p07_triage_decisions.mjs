// Validate owner notes against the pinned private triage model. No operational write.
import {readFileSync} from 'node:fs';
const fail=x=>{throw Error(x)};
const own=(x,keys)=>x&&typeof x==='object'&&!Array.isArray(x)&&Object.keys(x).every(k=>keys.has(k));
export function validateTriageDecisions(report,d){
 if(report?.version!==1||report.mode!=='PRIVATE_P07_TRIAGE_NO_WRITES'||d?.version!==1||d.sourceSha256!==report.sourceSha256||d.manifestSha256!==report.manifestSha256||d.catalogSha256!==report.catalogSha256)fail('STALE_TRIAGE_DECISION');
 const groups=new Map(report.jobs.map(x=>[x.family,x])),excel=new Map(report.excel.map(x=>[x.reviewId,x])),files=new Map(report.blocked.map(x=>[x.key,x]));
 if(!own(d.jobFamilies,new Set(groups.keys()))||!own(d.excel,new Set(excel.keys()))||!own(d.blocked,new Set(files.keys())))fail('UNKNOWN_TRIAGE_KEY');
 for(const [key,x] of Object.entries(d.jobFamilies)){if(!x||!['approve_alias','split','historical_only'].includes(x.action)||x.jobId!==null&&x.jobId!==undefined||key==='other'&&x.action==='approve_alias')fail('UNSAFE_JOB_DECISION')}
 for(const x of Object.values(d.excel))if(!['historical_only','review_link'].includes(x))fail('UNSAFE_EXCEL_DECISION');
 for(const [key,x] of Object.entries(d.blocked))if(!['archive_only','review_export'].includes(x)||x==='review_export'&&files.get(key).recovery!=='PDF_EXPORT_POSSIBLE_PENDING_ACCESS_CONTENT_AND_HASH')fail('UNSAFE_FILE_DECISION');
 return {status:'REVIEW_NOT_ACTIVATION',approvedAliasFamilies:Object.values(d.jobFamilies).filter(x=>x.action==='approve_alias').length,excelHistorical:Object.values(d.excel).filter(x=>x==='historical_only').length,excelLinkReview:Object.values(d.excel).filter(x=>x==='review_link').length,filesArchiveOnly:Object.values(d.blocked).filter(x=>x==='archive_only').length,filesExportReview:Object.values(d.blocked).filter(x=>x==='review_export').length,operationalWrites:0};
}
if(process.argv[1]&&process.argv[1].endsWith('p07_triage_decisions.mjs')){try{const [model,decision]=process.argv.slice(2);if(!model||!decision)fail('USAGE');console.log(JSON.stringify(validateTriageDecisions(JSON.parse(readFileSync(model,'utf8')),JSON.parse(readFileSync(decision,'utf8')))))}catch(e){console.error('TRIAGE_DECISION_STOP: '+(/^[A-Z0-9_]+$/.test(e.message)?e.message:'PRIVATE_DECISION_ERROR'));process.exitCode=2}}
