// Private owner worksheet. All decisions intentionally blank.
import {readFileSync,writeFileSync} from 'node:fs';
import {join} from 'node:path';
import {DatabaseSync} from 'node:sqlite';
const read=p=>JSON.parse(readFileSync(p,'utf8').replace(/^\uFEFF/,''));
const [source,sql,out]=process.argv.slice(2);
let stage='start';
try{
 if(!source||!sql||!out)throw Error('USAGE');
 stage='source';
 const proposals=read(join(source,'Bulk_d88be561a45f40bf','PRIVATE_proposals.json'));
 const plan=read(join(source,'Bulk_d88be561a45f40bf','PRIVATE_attachment_copies','plan.json'));
 const db=new DatabaseSync(':memory:');let jobs;try{stage='restore';db.exec('PRAGMA foreign_keys=OFF');db.exec(readFileSync(sql,'utf8').replace(/^\uFEFF/,''));db.exec('PRAGMA foreign_keys=ON');if(db.prepare('PRAGMA foreign_key_check').all().length)throw Error('RESTORE_FK_FAILED');stage='jobs';jobs=db.prepare('SELECT * FROM hr_jobs ORDER BY id').all().map(({id,department_id,title_ar,title_en,enabled})=>({id,department_id,title_ar,title_en,enabled}))}finally{db.close()}
 if(proposals.jobs.length!==24||proposals.excel.length!==41||plan.entries.filter(e=>e.disposition==='blocked').length!==9)throw Error('SOURCE_COUNTS_CHANGED');
 const body={version:1,sourceSha256:proposals.sourceSha256,catalogSha256:proposals.catalogSha256,availableJobs:jobs,jobMappings:proposals.jobs.map(j=>({key:j.key,sourceKind:j.sourceKind,sourceLabel:j.label,recordCount:j.recordIds.length,jobId:null,decisionReason:null})),excel:proposals.excel.map(e=>({reviewId:e.reviewId,suggestion:e.suggestion,decision:null,decisionReason:null})),blockedAttachments:plan.entries.filter(e=>e.disposition==='blocked').map(e=>({key:e.key,issues:e.issues,action:'quarantine'}))};
 stage='output';writeFileSync(out,JSON.stringify(body,null,2)+'\n',{flag:'wx'});
 console.log(JSON.stringify({status:'OWNER_DECISIONS_REQUIRED',jobGroups:body.jobMappings.length,records:body.jobMappings.reduce((n,x)=>n+x.recordCount,0),excel:body.excel.length,blockedAttachments:body.blockedAttachments.length}));
}catch(e){console.error('DECISION_TEMPLATE_STOP: '+(/^[A-Z0-9_]+$/.test(e.message)?e.message:'PRIVATE_INPUT_ERROR'));console.error('ERROR_STAGE: '+stage);console.error('ERROR_CODE: '+(e.code??'NONE'));process.exitCode=2}
