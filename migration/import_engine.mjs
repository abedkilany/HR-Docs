// Isolated SQLite rehearsal; no D1 client, credentials, network or SQL export.
import {DatabaseSync} from 'node:sqlite';
import {readFileSync,mkdirSync,realpathSync,lstatSync,statSync} from 'node:fs';
import {join} from 'node:path';
import {digest} from './source_snapshot.mjs';
import {rehearsalId} from './import_plan.mjs';
const contract=JSON.parse(readFileSync(new URL('./target_contract.json',import.meta.url),'utf8'));
const extra=readFileSync(new URL('./import_schema.sql',import.meta.url),'utf8');
const fail=x=>{throw Error(x)};
const json=JSON.stringify;
function validatePlan(plan){const {planSha256,...body}=plan;if(body.version!==1||body.mode!=='LOCAL_REHEARSAL_ONLY'||body.liveGate!=='BLOCKED_NO_IMPORT'||digest(body)!==planSha256||!Array.isArray(body.units)||new Set(body.units.map(u=>u.unit_key)).size!==body.units.length||body.units.some(u=>digest(u.payload)!==u.payload_sha256))fail('INVALID_IMPORT_PLAN');}
function transaction(db,fn){db.exec('BEGIN IMMEDIATE');try{const v=fn();db.exec('COMMIT');return v;}catch(e){db.exec('ROLLBACK');throw e;}}
function initialize(db,plan){transaction(db,()=>{
 for(const type of ['table','index','trigger'])for(const o of contract.schema.filter(o=>o.type===type))db.exec(o.sql);
 db.exec(extra);
 for(const r of contract.ledger)db.prepare('INSERT INTO hr_schema_migrations VALUES(?,?,1)').run(r.version,r.digest);
 for(const d of plan.catalog.departments)db.prepare('INSERT INTO hr_departments(id,code,name_ar,name_en,enabled,created_at_ms,updated_at_ms) VALUES(?,?,?,?,?,1,1)').run(d.id,d.code,d.name_ar,d.name_en,d.enabled);
 for(const j of plan.catalog.jobs)db.prepare('INSERT INTO hr_jobs(id,department_id,title_ar,title_en,enabled,created_at_ms,updated_at_ms) VALUES(?,?,?,?,?,1,1)').run(j.id,j.department_id,j.title_ar,j.title_en,j.enabled);
 db.prepare("INSERT INTO p07_run VALUES(1,?,?,?,?,0,'LOCAL_REHEARSAL_ONLY')").run(plan.planSha256,plan.sourceSha256,plan.catalogSha256,plan.units.length);
 });}
function projection(r){const p=r.proposal,t=r.timestamp;return {app:[r.applicationId,p.job_id,p.full_name,p.phone,p.email,'manual',p.status,1,t.createdAtMs,t.updatedAtMs],workflow:[r.applicationId,p.notes,p.rating,'',null,null,p.training_start,null,0],audit:[rehearsalId('audit',r.source.sourceKey),null,'migration.rehearsal','application',r.applicationId,t.updatedAtMs,rehearsalId('request',r.source.sourceKey),json({source_key:r.source.sourceKey,source_sha256:r.source.sourceSha256,mode:'LOCAL_REHEARSAL_ONLY'})]};}
const appCols='id,job_id,full_name,phone,email,source,status,revision,created_at_ms,updated_at_ms';
const workflowCols='application_id,notes,rating,evaluation,interview_local,interview_at_ms,training_start,archived_at_ms,auto_archive_paused';
const auditCols='id,actor_user_id,action,entity_type,entity_id,occurred_at_ms,request_id,detail_json';
function writeUnit(db,u,i){db.prepare('INSERT INTO p07_units VALUES(?,?,?,?,?)').run(i,u.unit_key,u.kind,u.payload_sha256,json(u.payload));if(u.kind!=='record')return;const r=u.payload;if(r.disposition==='rehearsed'){
 if(r.source.deleted||r.issues.length||!r.applicationId||r.applicationId!==rehearsalId('application',r.source.sourceKey))fail('UNSAFE_PROJECTION');
 const p=projection(r);db.prepare(`INSERT INTO hr_applications(${appCols}) VALUES(?,?,?,?,?,?,?,?,?,?)`).run(...p.app);db.prepare(`INSERT INTO hr_application_workflow(${workflowCols}) VALUES(?,?,?,?,?,?,?,?,?)`).run(...p.workflow);db.prepare(`INSERT INTO hr_audit_events(${auditCols}) VALUES(?,?,?,?,?,?,?,?)`).run(...p.audit);
 }else if(r.applicationId!==null||!['blocked','tombstone'].includes(r.disposition))fail('INVALID_DISPOSITION');
 db.prepare('INSERT INTO p07_records VALUES(?,?,?,?,?)').run(r.source.sourceKey,r.source.sourceSha256,u.unit_key,r.disposition,r.applicationId);
}
const rows=(db,sql,...args)=>db.prepare(sql).all(...args).map(r=>Object.values(r));
const eq=(a,b)=>json(a)===json(b);
function verify(db,plan){
 const state=db.prepare('SELECT * FROM p07_run WHERE id=1').get();
 if(!state||state.mode!=='LOCAL_REHEARSAL_ONLY'||state.plan_sha256!==plan.planSha256||state.source_sha256!==plan.sourceSha256||state.catalog_sha256!==plan.catalogSha256||state.unit_count!==plan.units.length||!Number.isSafeInteger(state.next_index)||state.next_index<0||state.next_index>plan.units.length)fail('RESUME_PLAN_MISMATCH');
 // Check schema including the additive tables, not only checkpoint counter.
 const reference=new DatabaseSync(':memory:');try{initialize(reference,plan);const q="SELECT type,name,sql FROM sqlite_schema WHERE sql IS NOT NULL ORDER BY type,name";if(!eq(rows(db,q),rows(reference,q)))fail('REHEARSAL_SCHEMA_DRIFT');}finally{reference.close();}
 if(rows(db,'PRAGMA foreign_key_check').length)fail('FOREIGN_KEY_DRIFT');
 const expected=plan.units.slice(0,state.next_index),actual=rows(db,'SELECT ordinal,unit_key,kind,payload_sha256,payload_json FROM p07_units ORDER BY ordinal');
 if(!eq(actual,expected.map((u,i)=>[i,u.unit_key,u.kind,u.payload_sha256,json(u.payload)])))fail('CHECKPOINT_CONTENT_DRIFT');
 const records=expected.filter(u=>u.kind==='record'), projected=records.filter(u=>u.payload.disposition==='rehearsed').map(u=>projection(u.payload));
 const ordered=a=>a.sort((x,y)=>x[0]<y[0]?-1:x[0]>y[0]?1:0);
 const check=(sql,want)=>{if(!eq(rows(db,sql),ordered(want)))fail('PROJECTED_CONTENT_DRIFT');};
 check('SELECT source_key,record_sha256,unit_key,disposition,application_id FROM p07_records ORDER BY source_key',records.map(u=>[u.payload.source.sourceKey,u.payload.source.sourceSha256,u.unit_key,u.payload.disposition,u.payload.applicationId]));
 check(`SELECT ${appCols} FROM hr_applications ORDER BY id`,projected.map(p=>p.app));check(`SELECT ${workflowCols} FROM hr_application_workflow ORDER BY application_id`,projected.map(p=>p.workflow));check(`SELECT ${auditCols} FROM hr_audit_events ORDER BY id`,projected.map(p=>p.audit));
 check('SELECT id,code,name_ar,name_en,enabled,revision,created_at_ms,updated_at_ms FROM hr_departments ORDER BY id',plan.catalog.departments.map(d=>[d.id,d.code,d.name_ar,d.name_en,d.enabled,1,1,1]));check('SELECT id,department_id,title_ar,title_en,enabled,revision,created_at_ms,updated_at_ms FROM hr_jobs ORDER BY id',plan.catalog.jobs.map(j=>[j.id,j.department_id,j.title_ar,j.title_en,j.enabled,1,1,1]));
 if(!eq(rows(db,'SELECT version,digest,applied_at_ms FROM hr_schema_migrations ORDER BY version'),contract.ledger.map(r=>[r.version,r.digest,1])))fail('REHEARSAL_LEDGER_DRIFT');
 for(const o of contract.schema.filter(o=>o.type==='table'&&!['hr_schema_migrations','hr_departments','hr_jobs','hr_applications','hr_application_workflow','hr_audit_events'].includes(o.name)))if(db.prepare(`SELECT COUNT(*) AS n FROM ${o.name}`).get().n!==0)fail('UNEXPECTED_RUNTIME_DATA');
 return state.next_index;
}
// Always construct a new private directory or explicitly resume the fixed rehearsal filename.
export function rehearse(plan,{directory,resume=false,batchSize=25,maxBatches=Infinity,afterUnit=()=>{}}){
 validatePlan(plan);if(!Number.isInteger(batchSize)||batchSize<1||batchSize>100||!(maxBatches===Infinity||Number.isInteger(maxBatches)&&maxBatches>=0))fail('INVALID_BATCH_LIMIT');
 if(!resume)mkdirSync(directory,{mode:0o700});const root=realpathSync(directory);if(!statSync(root).isDirectory())fail('PRIVATE_DIRECTORY_REQUIRED');const path=join(root,'PRIVATE_rehearsal.sqlite');
 if(resume){if(!lstatSync(path).isFile()||lstatSync(path).nlink!==1)fail('INVALID_REHEARSAL_FILE');}
 // For resume, verify read-only first, before any writable open.
 if(resume){const read=new DatabaseSync(path,{readOnly:true});try{verify(read,plan);}finally{read.close();}}
 const db=new DatabaseSync(path);try{db.exec('PRAGMA foreign_keys=ON');if(!resume)initialize(db,plan);let next=verify(db,plan),batches=0;
 while(next<plan.units.length&&batches<maxBatches){const start=next,end=Math.min(start+batchSize,plan.units.length);transaction(db,()=>{
 if(db.prepare('SELECT next_index FROM p07_run WHERE id=1').get().next_index!==start)fail('CONCURRENT_RESUME');
 for(let i=start;i<end;i++){writeUnit(db,plan.units[i],i);afterUnit(i);}
 if(db.prepare('UPDATE p07_run SET next_index=? WHERE id=1 AND next_index=?').run(end,start).changes!==1)fail('CHECKPOINT_UPDATE_FAILED');});next=end;batches++;}
 const final=verify(db,plan);return {mode:plan.mode,liveGate:plan.liveGate,status:final===plan.units.length?'LOCAL_REHEARSAL_COMPLETE':'LOCAL_REHEARSAL_PARTIAL',unitsCommitted:final,totalUnits:plan.units.length,projectedApplications:db.prepare('SELECT COUNT(*) n FROM hr_applications').get().n,tombstones:db.prepare("SELECT COUNT(*) n FROM p07_records WHERE disposition='tombstone'").get().n,blockedRecords:db.prepare("SELECT COUNT(*) n FROM p07_records WHERE disposition='blocked'").get().n};
 }finally{db.close();}
}
