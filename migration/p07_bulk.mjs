// Private read-only bulk proposals, bound to the previously verified source capture.
import {readFileSync,writeFileSync,readdirSync,lstatSync,mkdirSync,existsSync,statfsSync} from 'node:fs';
import {join,resolve} from 'node:path';
import {fileURLToPath} from 'node:url';
import {DatabaseSync} from 'node:sqlite';
import {createHash} from 'node:crypto';
import {compareCaptures,digest} from './source_snapshot.mjs';
import {attachmentPlan} from './attachment_plan.mjs';
import {rehearseAttachments} from './attachment_engine.mjs';
import {googleReadOnly} from './attachment_google_readonly.mjs';
import {findSqlite,verifyIdentity} from './p07_restore_match.mjs';
import {validateDecisions} from './review.mjs';
const knownManifest='d88be561a45f40bfa281e6851414b3e676deacad474cf4a9e4861af8c69b8d25';
const knownBackup='66be309f05911a4e13119e6f99cef086c97dcd3750b2016c5919e6d152412953';
const knownCatalog='5265b960be63fd997274c29d2f057018596aa61a1b6b6ad670e396bcce3ac129';
const read=p=>JSON.parse(readFileSync(p,'utf8').replace(/^\uFEFF/,''));
const fail=x=>{throw Error(x)};
const norm=x=>String(x??'').normalize('NFKC').trim().toLowerCase().replace(/\s+/g,' ');
const write=(p,v)=>writeFileSync(p,JSON.stringify(v,null,2)+'\n',{flag:'wx',mode:0o600});
const count=(a,k)=>Object.fromEntries([...new Set(a.map(x=>x[k]))].sort().map(v=>[v,a.filter(x=>x[k]===v).length]));
export function proposals(p,catalog,plan){
 const m=p.review.manifest,groups=new Map();
 for(const r of m.records.filter(r=>!r.deleted)){
  const j=r.chain?.latest??{},raw=r.raw?.answers?.[1]?.value, label=String(j.dep??j.sourceDepartment??raw??'').trim(),sourceKind=r.sourceKey.split(':')[0];
  const key=digest([sourceKind,label]);if(!groups.has(key))groups.set(key,{key,sourceKind,label,recordIds:[]});groups.get(key).recordIds.push(r.id);
 }
 const enabled=catalog.jobs.filter(j=>j.enabled===1&&catalog.departments.some(d=>d.id===j.department_id&&d.enabled===1));
 for(const g of groups.values()){
  const n=norm(g.label);const exact=n?enabled.filter(j=>[j.title_ar,j.title_en].some(x=>norm(x)===n)):[];
  const deps=n?catalog.departments.filter(d=>d.enabled===1&&[d.name_ar,d.name_en,d.code].some(x=>norm(x)===n)):[];
  const byDep=enabled.filter(j=>deps.some(d=>d.id===j.department_id));
  const candidates=[...new Set([...exact,...byDep].map(j=>j.id))];
  g.candidateJobIds=candidates;g.proposedJobId=exact.length===1&&candidates.length===1?exact[0].id:null;
  g.status=g.proposedJobId?'EXACT_TITLE_PROPOSAL':candidates.length?'OWNER_JOB_SELECTION':'CATALOG_GAP';
 }
 const jobs=[...groups.values()].sort((a,b)=>a.key.localeCompare(b.key));
 const excel=p.review.decisions.entries.map(e=>{const item=m.items.find(i=>i.reviewId===e.reviewId);const c=item.detail.candidates??[];return {...e,suggestion:c.length===1&&c[0].match==='name_and_phone'?'REVIEW_POSSIBLE_LINK':c.length?'REVIEW_MULTIPLE_OR_WEAK_MATCH':'REVIEW_SEPARATE_OR_UNKNOWN',suggestedCandidateId:c.length===1&&c[0].match==='name_and_phone'?c[0].recordId:null};});
 // Existing validator requires every item and keeps decisions pending. No auto-merge.
 validateDecisions(m,{...p.review.decisions,entries:excel});
 const other=m.items.filter(i=>!['job_mapping','excel_review','attachment'].includes(i.detail.type));
 const files=plan.entries.map(e=>({key:e.key,id:e.id,disposition:e.disposition,issues:e.issues,review:e.review,locations:e.locations}));
 const attachmentReviews=m.items.filter(i=>i.detail.type==='attachment').map(i=>({reviewId:i.reviewId,...i.detail,disposition:plan.entries.find(e=>e.id===i.detail.driveId)?.disposition??'blocked'}));
 const summary={active:m.records.filter(r=>!r.deleted).length,tombstones:m.records.filter(r=>r.deleted).length,jobGroups:jobs.length,jobGroupCounts:count(jobs,'status'),jobRecordCounts:Object.fromEntries([...new Set(jobs.map(g=>g.status))].map(s=>[s,jobs.filter(g=>g.status===s).reduce((n,g)=>n+g.recordIds.length,0)])),excelSuggestions:count(excel,'suggestion'),attachmentReviewCounts:count(attachmentReviews,'disposition'),otherReviewCounts:count(other.map(i=>i.detail),'type'),filePlan:plan.summary,gate:'BLOCKED_NO_IMPORT'};
 return {manifestSha256:p.review.manifestSha256,sourceSha256:p.sourceSha256,catalogSha256:digest([catalog.departments,catalog.jobs]),jobs,excel,other,files,attachmentReviews,summary};
}
export function findCapture(root,expected=knownManifest){
 const hits=[];for(const e of readdirSync(root,{withFileTypes:true})){if(!e.isDirectory()||e.isSymbolicLink()||!e.name.startsWith('Evidence_'))continue;const d=join(root,e.name,'PRIVATE_Source'),a=join(d,'PRIVATE_first.json'),b=join(d,'PRIVATE_second.json'),s=join(d,'summary.json');if(![a,b,s].every(existsSync))continue;if(lstatSync(d).isSymbolicLink()||[a,b,s].some(p=>!lstatSync(p).isFile()||lstatSync(p).isSymbolicLink()))fail('UNSAFE_SOURCE_PATH');if(read(s).manifestSha256!==expected)continue;const first=read(a),second=read(b),prepared=compareCaptures(first,second);if(prepared.review.manifestSha256!==expected)fail('SOURCE_MANIFEST_CHANGED');hits.push({first,second,prepared});}
 if(!hits.length)fail('VERIFIED_CAPTURE_NOT_FOUND');if(new Set(hits.map(x=>x.prepared.sourceSha256)).size!==1)fail('CAPTURE_AMBIGUOUS');return hits[0];
}
function catalogFromRestore(root,project){
 const sql=join(root,'D1_Backup.sql');if(createHash('sha256').update(readFileSync(sql)).digest('hex')!==knownBackup)fail('BACKUP_HASH_CHANGED');verifyIdentity(read(join(project,'wrangler.dev.json')));
 const contract=read(join(project,'migration','target_contract.json'));const tables=[...contract.schema.filter(x=>x.type==='table').map(x=>x.name),'p01_oauth_state','p01_storage','p01_backup_source','p01_backup_restored'];if(tables.length!==25)fail('CONTRACT_TABLE_COUNT');
 const db=new DatabaseSync(findSqlite(join(root,'Restore_Test_20261218_003635'),tables),{readOnly:true});try{const departments=db.prepare('SELECT id,code,name_ar,name_en,enabled FROM hr_departments ORDER BY id').all(),jobs=db.prepare('SELECT id,department_id,title_ar,title_en,enabled FROM hr_jobs ORDER BY id').all();if(digest([departments,jobs])!==knownCatalog)fail('CATALOG_HASH_CHANGED');return {departments,jobs};}finally{db.close();}
}
async function main(){const root=resolve(process.argv[2]??''),project=resolve(fileURLToPath(new URL('..',import.meta.url)));if(process.argv.length!==3)fail('USAGE');const {first,second,prepared}=findCapture(root),plan=attachmentPlan(first,second),catalog=catalogFromRestore(root,project),report=proposals(prepared,catalog,plan);
 const out=join(root,'Bulk_'+knownManifest.slice(0,16));if(!existsSync(out))mkdirSync(out,{mode:0o700});if(!lstatSync(out).isDirectory()||lstatSync(out).isSymbolicLink())fail('UNSAFE_OUTPUT_DIRECTORY');const rp=join(out,'PRIVATE_proposals.json');if(existsSync(rp)){if(!lstatSync(rp).isFile()||lstatSync(rp).isSymbolicLink()||digest(read(rp))!==digest(report))fail('BULK_PROPOSALS_CHANGED');}else write(rp,report);
 console.log(JSON.stringify(report.summary,null,2));const disk=statfsSync(root,{bigint:true});if(disk.bavail*disk.bsize<BigInt(plan.summary.twoCopyKnownBytes)+1073741824n)fail('LOCAL_CAPACITY_INSUFFICIENT');const token=process.env.HR_MIGRATION_READONLY_TOKEN;if(!token)fail('READONLY_TOKEN_REQUIRED');
 const dest=join(out,'PRIVATE_attachment_copies');const result=await rehearseAttachments(plan,{output:dest,resume:existsSync(dest),adapter:googleReadOnly(token),concurrency:4,continueOnError:true,progress:({finished,total,verified,failed})=>console.log(`ATTACHMENTS ${finished}/${total} VERIFIED=${verified} FAILED=${failed}`)});
 const privateResult=join(out,'PRIVATE_attachment_result_'+Date.now()+'.json');write(privateResult,result);const {failures,...safe}=result;const publicResult={...safe,failureCounts:count(failures,'code'),gate:'BLOCKED_NO_IMPORT'};console.log(JSON.stringify(publicResult,null,2));if(result.failed||result.blocked||result.notAttempted)process.exitCode=2;
}
if(process.argv[1]&&resolve(process.argv[1])===fileURLToPath(import.meta.url)){try{await main()}catch(e){console.error('BULK_STOP: '+(/^[A-Z0-9_]{1,80}$/.test(e.message)?e.message:'PRIVATE_IO_OR_READ_FAILED'));process.exitCode=2;}}
