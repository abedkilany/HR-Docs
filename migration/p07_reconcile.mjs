// Redacted actual DEV export reconciliation. Reads only local SQL and private plans.
import {readFileSync,writeFileSync} from 'node:fs';
import {createHash} from 'node:crypto';
import {DatabaseSync} from 'node:sqlite';
import {join} from 'node:path';
const fail=x=>{throw Error(x)};
const load=p=>JSON.parse(readFileSync(p,'utf8').replace(/^\uFEFF/,''));
function restore(p){const d=new DatabaseSync(':memory:');d.exec('PRAGMA foreign_keys=OFF');d.exec(readFileSync(p,'utf8').replace(/^\uFEFF/,''));d.exec('PRAGMA foreign_keys=ON');if(d.prepare('PRAGMA integrity_check').get().integrity_check!=='ok'||d.prepare('PRAGMA foreign_key_check').all().length)fail('SQL_RESTORE_FAILED');return d}
const tableHash=(d,n)=>{const h=createHash('sha256');for(const r of d.prepare('SELECT * FROM "'+n+'" ORDER BY 1').iterate())h.update(JSON.stringify(r));return h.digest('hex')};
export function reconcile(prePath,nowPath,sourceRoot){const pre=restore(prePath),now=restore(nowPath);try{
 const tables=pre.prepare("SELECT name FROM sqlite_schema WHERE type='table' AND (name GLOB 'hr_*' OR name GLOB 'p01_*' OR name GLOB 'p07_trial_*') ORDER BY name").all().map(x=>x.name);
 const changed=tables.filter(n=>tableHash(pre,n)!==tableHash(now,n));const archiveChanged=changed.filter(n=>n.startsWith('p07_trial_')),operationalChanged=changed.filter(n=>n.startsWith('hr_')||n.startsWith('p01_'));
 const previousAudit=new Map(pre.prepare('SELECT * FROM hr_audit_events').all().map(r=>[r.id,r]));
 const currentAudit=new Map(now.prepare('SELECT * FROM hr_audit_events').all().map(r=>[r.id,r]));
 const auditPreserved=[...previousAudit].every(([id,r])=>JSON.stringify(currentAudit.get(id))===JSON.stringify(r));
 const auditAdditions=[...currentAudit].filter(([id])=>!previousAudit.has(id)).map(([,r])=>r.action);
 const allowedAudit=auditPreserved&&auditAdditions.every(x=>x==='system.archive_run');
 const unexpectedOperational=operationalChanged.filter(x=>x!=='hr_audit_events'||!allowedAudit);
 const release=now.prepare('SELECT active,tombstones,excel_review,files,verified,blocked,chunk_count FROM p07_trial_release WHERE id=1').get();if(!release||release.active!==474||release.tombstones!==1||release.excel_review!==41||release.files!==414||release.verified!==405||release.blocked!==9||release.chunk_count!==955)fail('ARCHIVE_RELEASE_DRIFT');
 const proposals=load(join(sourceRoot,'Bulk_d88be561a45f40bf','PRIVATE_proposals.json'));
 const plan=load(join(sourceRoot,'Bulk_d88be561a45f40bf','PRIVATE_attachment_copies','plan.json'));
 const blocked=plan.entries.filter(e=>e.disposition==='blocked').map(e=>({key:e.key,issues:e.issues}));
 const jobs=proposals.jobs.map(j=>({key:j.key,status:j.status,records:j.recordIds.length}));
 const excel=proposals.excel.map(e=>({reviewId:e.reviewId,suggestion:e.suggestion}));
 const count=n=>now.prepare('SELECT count(*) n FROM '+n).get().n;
 return {status:archiveChanged.length||unexpectedOperational.length?'DRIFT_REVIEW':'PASS',archive:release,archiveChanged,operationalChanged,audit:{preserved:auditPreserved,addedActions:auditAdditions},operational:{applications:count('hr_applications'),attachments:count('hr_attachments'),auditEvents:count('hr_audit_events')},activation:{eligibleJobGroups:jobs.filter(j=>j.status==='EXACT_TITLE_PROPOSAL').length,unresolvedJobGroups:jobs.filter(j=>j.status!=='EXACT_TITLE_PROPOSAL').length,unresolvedRecords:jobs.filter(j=>j.status!=='EXACT_TITLE_PROPOSAL').reduce((n,j)=>n+j.records,0),excelReview:excel.length},exceptions:{blockedAttachments:blocked,jobGroups:jobs,excelReview:excel}};
 }finally{pre.close();now.close()}}
if(process.argv[1]&&process.argv[1].endsWith('p07_reconcile.mjs')){const [pre,now,source,out]=process.argv.slice(2);try{if(!pre||!now||!source||!out)fail('USAGE');const r=reconcile(pre,now,source);writeFileSync(out,JSON.stringify(r,null,2)+'\n',{flag:'wx'});console.log(JSON.stringify({status:r.status,archive:r.archive,archiveChanged:r.archiveChanged,operationalChanged:r.operationalChanged,audit:r.audit,operational:r.operational,activation:r.activation,blockedAttachments:r.exceptions.blockedAttachments.length}));}catch(e){console.error('RECONCILE_STOP: '+(/^[A-Z0-9_]+$/.test(e.message)?e.message:'PRIVATE_RECONCILIATION_ERROR'));process.exitCode=2}}
