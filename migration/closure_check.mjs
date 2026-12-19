// One aggregate, fail-closed read-only acceptance report. No credentials or identities in report.
import {preparePreflight,assess,readTarget,checkDestination,d1ReadOnlyPreflight,driveReadOnlyPreflight} from './preflight.mjs';
import {prepareActivation} from './activation.mjs';
const safeCode=e=>/^[A-Z0-9_]{1,100}$/.test(e?.message??'')?e.message:'PRIVATE_CHECK_FAILED';
export async function closureCheck(input,review,{live=false,checks=null}={}){
 const p=preparePreflight(input),a=prepareActivation(input,review);const outcomes={},observed={};
 const names=['target','primary','backup'];if(live){if(!checks||names.some(n=>typeof checks[n]!=='function'))throw Error('READ_CHECKS_REQUIRED');await Promise.all(names.map(async n=>{try{observed[n]=await checks[n](p);outcomes[n]='READ_COMPLETED';}catch(e){outcomes[n]=safeCode(e);}}));}else for(const n of names)outcomes[n]='NOT_RUN';
 const report=assess(p,{...observed,d1Quota:input.d1Quota,evidence:input.evidence});
 return {status:'BLOCKED_NO_LIVE_IMPORT',mode:live?'READ_ONLY':'OFFLINE',bindingSha256:p.binding.sha256,activationPlanSha256:a.planSha256,counts:{...report.summary,activationProposals:a.projections.length,historicalDecisions:a.history.length,associationDecisions:a.links.length,unresolvedDecisions:a.unresolved.length},checks:outcomes,gates:report.gates,capacity:report.capacity,remaining:['D1_COMPATIBLE_SCHEMA_AND_WRITER_RELEASE','DRIVE_SCOPED_WRITER_AND_RUNTIME_ACCOUNT_ACCESS','OWNER_REVIEW_OF_EXCEPTIONS_AND_LIFECYCLE','INDEPENDENT_BACKUP_AND_RESTORE','OWNER_STAGING_AUTHORIZATION','REAL_STAGING_AND_RECONCILIATION','WINDOWS_FLUTTER_VERIFICATION'],remoteWrites:0};
}
export function privateReadChecks(env){if(env.HR_P07_PREFLIGHT_READ!=='APPROVED_PRIVATE_READ')throw Error('READ_APPROVAL_REQUIRED');return {target:p=>readTarget(d1ReadOnlyPreflight(p.binding.identity,env.HR_P07_D1_READ_TOKEN)),primary:p=>checkDestination(driveReadOnlyPreflight(env.HR_P07_PRIMARY_READ_TOKEN),p.binding.destinations.primary,p.excludedIds),backup:p=>checkDestination(driveReadOnlyPreflight(env.HR_P07_BACKUP_READ_TOKEN),p.binding.destinations.backup,p.excludedIds)};}
