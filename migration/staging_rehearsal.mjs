// P07_11: integrated local rehearsal only. No D1/Drive destination writes.
import {mkdir, lstat, readFile, open, unlink, readdir} from 'node:fs/promises';
import {join,resolve} from 'node:path';
import {planImport} from './import_plan.mjs';
import {attachmentPlan} from './attachment_plan.mjs';
import {rehearse} from './import_engine.mjs';
import {rehearseAttachments} from './attachment_engine.mjs';
import {digest} from './source_snapshot.mjs';
const fail=code=>{throw Error(code)};
async function info(p){try{return await lstat(p)}catch(e){if(e.code==='ENOENT')return null;throw e;}}
async function safeDir(p){const s=await info(p);if(s&&(!s.isDirectory()||s.isSymbolicLink()))fail('UNSAFE_WORKSPACE');return !!s;}
async function safeRead(p){const s=await info(p);if(!s?.isFile()||s.isSymbolicLink()||s.nlink!==1)fail('UNSAFE_MANIFEST');return JSON.parse(await readFile(p,'utf8'));}
export function integratedPlan(input){
 const records=planImport(input),files=attachmentPlan(input.first,input.second);
 if(records.sourceSha256!==files.sourceSha256)fail('SOURCE_PLAN_MISMATCH');
 const refs=records.units.filter(u=>u.kind==='attachment_reference').map(u=>u.payload);
 const fileRefs=files.entries.flatMap(e=>e.locations.map(location=>({id:e.id,location})));
 const bag=a=>a.map(x=>digest(x)).sort();
 if(JSON.stringify(bag(refs))!==JSON.stringify(bag(fileRefs)))fail('REFERENCE_RECONCILIATION_FAILED');
 const body={version:1,mode:'INTEGRATED_LOCAL_REHEARSAL_ONLY',sourceSha256:records.sourceSha256,recordPlanSha256:records.planSha256,filePlanSha256:files.planSha256};
 return {identity:{...body,sha256:digest(body)},records,files};
}
export function reconcile(p,r,a){
 const rc=p.records.counts,fc=p.files.summary;
 if(r.status!=='LOCAL_REHEARSAL_COMPLETE'||r.unitsCommitted!==p.records.units.length||r.totalUnits!==p.records.units.length||r.projectedApplications!==rc.rehearsable||r.blockedRecords!==rc.blocked||r.tombstones!==rc.tombstones||rc.active!==rc.rehearsable+rc.blocked)fail('RECORD_RECONCILIATION_FAILED');
 const expectedBytes=p.files.entries.filter(e=>e.disposition!=='blocked').reduce((n,e)=>n+e.size,0);
 if(a.verified+a.blocked!==fc.uniqueFiles||a.blocked!==fc.blocked||a.unparsed!==fc.unparsed||a.verified!==a.archiveOnly+a.runtimeCandidates||a.archiveOnly<fc.archiveOnly||a.runtimeCandidates>fc.runtimeCandidates||a.bytesPerCopy!==expectedBytes)fail('FILE_RECONCILIATION_FAILED');
 const blockers=['LIVE_TARGET_IDENTITY_SCHEMA_QUOTA_NOT_VERIFIED','REAL_SOURCE_CAPTURE_AND_AUTHORIZATION_NOT_VERIFIED','LIVE_D1_ADAPTER_NOT_IMPLEMENTED','LIVE_DRIVE_DESTINATION_ADAPTER_NOT_IMPLEMENTED','OPERATIONAL_ATTACHMENT_LINKAGE_NOT_IMPLEMENTED','INDEPENDENT_BACKUP_RESTORE_NOT_VERIFIED','OWNER_APPROVAL_REQUIRED','BROWSER_WINDOWS_ACCEPTANCE_NOT_VERIFIED','LEGACY_WORKFLOW_AND_SOURCE_SEMANTICS_NOT_RESOLVED'];
 if(rc.blocked)blockers.push('BLOCKED_RECORDS');if(rc.unresolvedExcel)blockers.push('UNRESOLVED_EXCEL');if(rc.excelProposals)blockers.push('EXCEL_PROPOSALS_NOT_APPLIED');if(fc.blocked||fc.unparsed)blockers.push('ATTACHMENT_EXCEPTIONS');
 return {status:'LOCAL_REHEARSAL_RECONCILED',liveGate:'BLOCKED_NO_IMPORT',records:{active:rc.active,projected:r.projectedApplications,blocked:r.blockedRecords,tombstones:r.tombstones,units:r.unitsCommitted,unresolvedExcel:rc.unresolvedExcel},files:{unique:fc.uniqueFiles,verified:a.verified,blocked:a.blocked,unparsed:a.unparsed,archiveOnly:a.archiveOnly,runtimeCandidates:a.runtimeCandidates,bytesPerCopy:a.bytesPerCopy,operationalLinksCreated:0,independentBackupVerified:false},blockers};
}
// No arbitrary destination supplied to engines; one new private root, two fixed subdirectories.
// If initialization is interrupted before either engine's own valid manifest exists, fail closed.
export async function runIntegrated(input,{directory,adapter,resume=false,batchSize=25,afterUnit,afterPrimary}={}){
 const p=integratedPlan(input),root=resolve(directory),manifest=join(root,'integration.json'),lock=join(root,'RUN.lock');
 if(!adapter||typeof adapter.metadata!=='function'||typeof adapter.read!=='function')fail('READONLY_ADAPTER_REQUIRED');
 if(!resume){await mkdir(root,{mode:0o700});const h=await open(manifest,'wx',0o600);try{await h.writeFile(JSON.stringify(p.identity));await h.sync();}finally{await h.close();}}
 else{if(!await safeDir(root))fail('WORKSPACE_MISSING');if(digest(await safeRead(manifest))!==digest(p.identity))fail('INTEGRATION_PLAN_CHANGED');}
 const h=await open(lock,'wx',0o600);
 try{
  const allowed=new Set(['integration.json','RUN.lock','records','attachments']);for(const name of await readdir(root))if(!allowed.has(name))fail('UNEXPECTED_WORKSPACE_CONTENT');
  const rd=join(root,'records'),ad=join(root,'attachments');const rr=await safeDir(rd),ar=await safeDir(ad);
  if(ar&&!rr)fail('INCONSISTENT_PHASE_ORDER');
  const records=rehearse(p.records,{directory:rd,resume:rr,batchSize,afterUnit});
  const files=await rehearseAttachments(p.files,{output:ad,adapter,resume:ar,afterPrimary});
  return reconcile(p,records,files);
 }finally{await h.close();await unlink(lock);}
}
