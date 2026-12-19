// Offline preflight and completion verification. Never writes to D1 or Drive.
import {DatabaseSync} from 'node:sqlite';
import {readFileSync} from 'node:fs';
import {resolve} from 'node:path';
import {fileURLToPath} from 'node:url';
import {prepareP07Applications,ACTIVATION_PLAN_SHA256} from '../cloudflare/p07_activation.mjs';
const fail=code=>{throw Error(code)};
const columns='id,source_key,source_label,family_key,original_job,original_status_json,status,full_name,phone,email,activation_plan_sha256';
const fields=columns.split(',');
const project=r=>fields.map(k=>r[k]);
const sorted=rows=>rows.sort((a,b)=>a[0].localeCompare(b[0]));
export function checkMapping(db,{completed=false}={}){
 if(db.prepare('PRAGMA integrity_check').get().integrity_check!=='ok'||db.prepare('PRAGMA foreign_key_check').all().length)fail('P07_RESTORE_INTEGRITY');
 const records=db.prepare('SELECT id,source_key,deleted,original_job,original_state_json,full_name,phone,email FROM p07_trial_records WHERE deleted=0 ORDER BY id').all();
 const prepared=prepareP07Applications(records);
 if(db.prepare('SELECT excel_review FROM p07_trial_release WHERE id=1').get()?.excel_review!==41)fail('P07_EXCEL_ARCHIVE_COUNT_DRIFT');
 const state=db.prepare('SELECT * FROM p07_activation_state WHERE id=1').get();
 const run=db.prepare('SELECT state,plan_sha256 FROM p07_drive_run WHERE id=1').get();
 if(state?.plan_sha256!==ACTIVATION_PLAN_SHA256||run?.plan_sha256!==ACTIVATION_PLAN_SHA256)fail('P07_PLAN_MISMATCH');
 const plan=db.prepare("SELECT COUNT(*) total,SUM(kind='copy') copies,SUM(kind='export_pdf') pdf,SUM(kind='archive_only') archive,SUM(state='pending') pending,SUM(state='reserved') reserved,SUM(state='verified') verified,SUM(state='blocked') blocked,SUM(state='archive_only') retained FROM p07_drive_plan").get();
 if(plan.total!==356||plan.copies!==347||plan.pdf!==7||plan.archive!==2||plan.retained!==2)fail('P07_PLAN_COUNT_DRIFT');
 const apps=db.prepare('SELECT '+columns+' FROM p07_operational_applications ORDER BY id').all();
 const files=db.prepare('SELECT file_key,application_id,drive_id,sha256,bytes FROM p07_operational_attachments ORDER BY file_key').all();
 if(completed){
  if(run.state!=='complete'||state.state!=='complete'||plan.pending!==0||plan.reserved!==0||plan.verified+plan.blocked!==354||state.activated_records!==464||state.historical_records!==10)fail('P07_NOT_COMPLETE');
  if(JSON.stringify(sorted(apps.map(project)))!==JSON.stringify(sorted(prepared.applications.map(project))))fail('P07_COMPLETION_APPLICATION_DRIFT');
  const expected=db.prepare("SELECT p.file_key,p.record_id AS application_id,p.destination_id AS drive_id,p.verified_sha256 AS sha256,p.verified_bytes AS bytes FROM p07_drive_plan p JOIN p07_operational_applications a ON a.id=p.record_id WHERE p.state='verified' ORDER BY p.file_key").all();
  if(expected.some(r=>typeof r.drive_id!=='string'||!r.drive_id||!/^[a-f0-9]{64}$/.test(r.sha256)||!Number.isSafeInteger(r.bytes)||r.bytes<=0)||JSON.stringify(files)!==JSON.stringify(expected)||files.length!==state.linked_files)fail('P07_COMPLETION_ATTACHMENT_DRIFT');
 }else if(run.state!=='awaiting_owner'||state.state!=='awaiting_upload'||apps.length||files.length||plan.pending!==354||plan.reserved!==0)fail('P07_PREFLIGHT_STATE_DRIFT');
 return {status:completed?'P07_COMPLETION_VERIFY_PASS':'P07_OWNER_MAPPING_PREFLIGHT_PASS',sourceGroups:24,families:12,records:474,eligible:464,historical:10,excelArchived:41,verifiedFiles:plan.verified,blockedFiles:plan.blocked,linkedFiles:files.length,remoteWrites:0};
}
if(process.argv[1]&&resolve(process.argv[1])===fileURLToPath(import.meta.url)){
 const db=new DatabaseSync(':memory:');
 try{
  const [path,mode,...extra]=process.argv.slice(2);
  if(!path||extra.length||(mode!==undefined&&mode!=='--completed'))fail('USAGE');
  db.exec('PRAGMA foreign_keys=OFF');
  db.exec(readFileSync(path,'utf8').replace(/^\uFEFF/,''));
  db.exec('PRAGMA foreign_keys=ON');
  console.log(JSON.stringify(checkMapping(db,{completed:mode==='--completed'})));
 }catch(e){console.error('P07_MAPPING_CHECK_STOP: '+(/^[A-Z0-9_]+$/.test(e.message)?e.message:'PRIVATE_CHECK_FAILED'));process.exitCode=2;}
 finally{db.close();}
}
