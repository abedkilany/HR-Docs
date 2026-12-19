import {closureCheck,privateReadChecks} from './closure_check.mjs';
import {preparePreflight} from './preflight.mjs';
import {googleDestinationReadOnly} from './remote_drive.mjs';
import {checkCopyAccess} from './cloud_drive_candidate.mjs';
import {schemaCandidate} from './cloud_schema_candidate.mjs';
const fail=x=>{throw Error(x)}, safe=e=>/^[A-Z0-9_]{1,100}$/.test(e?.message??'')?e.message:'PRIVATE_CHECK_FAILED';
export async function checkCloudClosure(input,review,{live=false,checks=null}={}){
 const base=await closureCheck(input,review,{live,checks});const plan=preparePreflight(input);const extra={};const names=['primaryCopy','backupCopy','runtimeFolder'];
 if(live){if(!checks||names.some(n=>typeof checks[n]!=='function'))fail('CLOUD_READ_CHECKS_REQUIRED');await Promise.all(names.map(async n=>{try{extra[n]=await checks[n](plan);}catch(e){extra[n]={status:safe(e)};}}));}else for(const n of names)extra[n]={status:'NOT_RUN'};
 return {...base,cloudChecks:extra,schemaCandidate:{status:'LOCAL_CANDIDATE_ONLY',sha256:schemaCandidate({quarantine:true,runtime:true}).hash},remaining:['VERIFIED_D1_BINDING_AND_REAL_BATCH_BEHAVIOR','RELEASE_SCOPED_D1_AND_DRIVE_WRITE_PATH','REAL_RUNTIME_TOKEN_FILE_ACCESS','OWNER_EXCEPTION_REVIEW','INDEPENDENT_BACKUP_AND_RESTORE','OWNER_STAGING_AUTHORIZATION','REAL_STAGING_AND_RECONCILIATION','WINDOWS_FLUTTER_VERIFICATION'],status:'BLOCKED_NO_LIVE_IMPORT',remoteWrites:0};
}
export function cloudReadChecks(env){const original=privateReadChecks(env);return {...original,primaryCopy:p=>checkCopyAccess(p.drive,'primary',env.HR_P07_PRIMARY_READ_TOKEN),backupCopy:p=>checkCopyAccess(p.drive,'backup',env.HR_P07_BACKUP_READ_TOKEN),async runtimeFolder(p){const a=googleDestinationReadOnly({token:env.HR_P07_RUNTIME_READ_TOKEN});const m=await a.metadata(p.binding.destinations.primary.folder);if(await a.account()!==p.binding.destinations.primary.account||m?.id!==p.binding.destinations.primary.folder||m.trashed!==false||m.mimeType!=='application/vnd.google-apps.folder')fail('RUNTIME_FOLDER_UNAVAILABLE');return {status:'OPERATOR_TOKEN_FOLDER_READ_MATCH_NOT_WORKER_PROOF'};}};}
