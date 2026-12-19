// Activates only status-compatible legacy cases in an isolated P07 DEV model.
import {classifyJobLabel} from './historical.mjs';
import {verifyOwnerMapping} from './p07_owner_mapping.mjs';

export const ACTIVATION_PLAN_SHA256='1d162f93e05dbe3e134cdc9ab3c244010080c44da823ab0d796e9a3f1dcd0975';
const statuses=new Set(['new','review','hold','interview','approved','rejected']);
const fail=code=>{throw Error(code)};

export function prepareP07Applications(records){
 if(!Array.isArray(records)||records.length!==474)fail('P07_ACTIVE_RECORD_COUNT');
 const seenIds=new Set(),seenSources=new Set(),applications=[],historicalByReason={unsupported_status:0,invalid_required_contact:0};
 for(const r of records){
  if(!r||r.deleted!==0||typeof r.id!=='string'||!/^[a-f0-9]{64}$/.test(r.id)||typeof r.source_key!=='string'||seenIds.has(r.id)||seenSources.has(r.source_key))fail('P07_SOURCE_IDENTITY_INVALID');
  seenIds.add(r.id);seenSources.add(r.source_key);
  const status=JSON.parse(r.original_state_json),family=classifyJobLabel(r.original_job),type=r.source_key.split(':')[0];
  if(!['form','journal'].includes(type)||typeof r.original_job!=='string')fail('P07_SOURCE_FIELDS_INVALID');
  if(!statuses.has(status)){historicalByReason.unsupported_status++;continue;}
  if(typeof r.full_name!=='string'||r.full_name.trim().length<1||r.full_name.trim().length>160||typeof r.phone!=='string'||r.phone.length<3||r.phone.length>40||typeof r.email!=='string'||r.email.length>254){historicalByReason.invalid_required_contact++;continue;}
  applications.push({id:r.id,source_key:r.source_key,source_label:'legacy:'+type,family_key:family.key,original_job:r.original_job,original_status_json:r.original_state_json,status,full_name:r.full_name,phone:r.phone,email:r.email,activation_plan_sha256:ACTIVATION_PLAN_SHA256});
 }
 verifyOwnerMapping(records,classifyJobLabel);
 const historical=Object.values(historicalByReason).reduce((a,b)=>a+b,0);
 if(applications.length!==464||historical!==10||historicalByReason.unsupported_status!==5||historicalByReason.invalid_required_contact!==5||new Set(applications.map(x=>x.family_key)).size!==12)fail('P07_ACTIVATION_RECONCILIATION');
 return {applications,historical,historicalByReason};
}

export async function activateP07(env,actorId){
 const db=env.DB,state=await db.prepare('SELECT * FROM p07_activation_state WHERE id=1').first();
 if(!state||state.plan_sha256!==ACTIVATION_PLAN_SHA256)fail('P07_ACTIVATION_PLAN_MISMATCH');
 if(state.state==='complete')return {state:'complete',activated:state.activated_records,historical_only:state.historical_records,linked_files:state.linked_files};
 const pending=await db.prepare("SELECT COUNT(*) AS n FROM p07_drive_plan WHERE state IN ('pending','reserved')").first();if(pending?.n!==0)fail('P07_UPLOADS_PENDING');
 const records=(await db.prepare('SELECT id,source_key,deleted,original_job,original_state_json,full_name,phone,email FROM p07_trial_records WHERE deleted=0 ORDER BY id').all()).results;
 const prepared=prepareP07Applications(records),now=Date.now();
 const statements=prepared.applications.map(r=>db.prepare(`INSERT INTO p07_operational_applications(id,source_key,source_label,family_key,original_job,original_status_json,status,full_name,phone,email,activation_plan_sha256,activated_at_ms) VALUES(?,?,?,?,?,?,?,?,?,?,?,?) ON CONFLICT(source_key) DO NOTHING`).bind(r.id,r.source_key,r.source_label,r.family_key,r.original_job,r.original_status_json,r.status,r.full_name,r.phone,r.email,r.activation_plan_sha256,now));
 statements.push(db.prepare(`INSERT OR IGNORE INTO p07_operational_attachments(file_key,application_id,drive_id,sha256,bytes,linked_at_ms) SELECT p.file_key,p.record_id,p.destination_id,p.verified_sha256,p.verified_bytes,? FROM p07_drive_plan p JOIN p07_operational_applications a ON a.id=p.record_id WHERE p.state='verified' AND p.destination_id IS NOT NULL AND p.verified_sha256 IS NOT NULL AND p.verified_bytes>0`).bind(now));
 const detail=JSON.stringify({plan:ACTIVATION_PLAN_SHA256,activated:prepared.applications.length,historical_only:prepared.historical});
 statements.push(db.prepare(`INSERT INTO hr_audit_events(id,actor_user_id,action,entity_type,entity_id,occurred_at_ms,request_id,detail_json) SELECT 'p07-activation-v1',?,'p07.activate','p07_release','p07-legacy-applications',?,'p07-activation-v1',? WHERE NOT EXISTS(SELECT 1 FROM hr_audit_events WHERE id='p07-activation-v1')`).bind(actorId,now,detail));
 statements.push(db.prepare(`UPDATE p07_activation_state SET state='complete',activated_records=?,historical_records=?,linked_files=(SELECT COUNT(*) FROM p07_operational_attachments),updated_at_ms=? WHERE id=1 AND plan_sha256=? AND state='awaiting_upload'`).bind(prepared.applications.length,prepared.historical,now,ACTIVATION_PLAN_SHA256));
 await db.batch(statements);
 const result=await db.prepare('SELECT state,activated_records,historical_records,linked_files FROM p07_activation_state WHERE id=1').first();
 if(result?.state!=='complete'||result.activated_records!==464||result.historical_records!==10)fail('P07_ACTIVATION_COMMIT_MISMATCH');
 const actual=(await db.prepare('SELECT id,source_key,source_label,family_key,original_job,original_status_json,status,full_name,phone,email,activation_plan_sha256 FROM p07_operational_applications ORDER BY id').all()).results;
 const expected=prepared.applications.map(x=>[x.id,x.source_key,x.source_label,x.family_key,x.original_job,x.original_status_json,x.status,x.full_name,x.phone,x.email,x.activation_plan_sha256]);
 const got=actual.map(x=>[x.id,x.source_key,x.source_label,x.family_key,x.original_job,x.original_status_json,x.status,x.full_name,x.phone,x.email,x.activation_plan_sha256]);
 if(JSON.stringify(got)!==JSON.stringify(expected.sort((a,b)=>a[0].localeCompare(b[0]))))fail('P07_ACTIVATION_ROW_MISMATCH');
 const links=await db.prepare('SELECT COUNT(*) AS n FROM p07_operational_attachments').first();if(links?.n!==result.linked_files)fail('P07_ATTACHMENT_LINK_MISMATCH');
 return {state:'complete',activated:464,historical_only:10,linked_files:links.n,historical_by_reason:prepared.historicalByReason};
}
