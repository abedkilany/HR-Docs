// P07_11C — read-only preflight, never grants write permission.
import {readFileSync} from 'node:fs';
import {digest,SOURCES,compareCaptures} from './source_snapshot.mjs';
import {prepareRemote,createCloudflareD1} from './remote_d1.mjs';
import {prepareDrive,googleDestinationReadOnly} from './remote_drive.mjs';
import {integratedPlan} from './staging_rehearsal.mjs';
import {inspect} from './target_check.mjs';
const contract=JSON.parse(readFileSync(new URL('./target_contract.json',import.meta.url),'utf8'));
const sql=readFileSync(new URL('./target_probe.sql',import.meta.url),'utf8').trim().replace(/;$/,'');
const ROOT='1EnCyV1hqNNlnoZkUpv-AvpwlMKV9ulLxU1RVAoBE4jwhi5RqbybVdwZ1SdzaTuRfHKfRZ5VM';
const fail=c=>{throw Error(c)}, id=x=>typeof x==='string'&&/^[\w-]{1,256}$/.test(x), nonneg=x=>Number.isSafeInteger(x)&&x>=0;
const FOLDER='application/vnd.google-apps.folder';
const stableRows=r=>r[0].results.map(x=>JSON.stringify([x.kind,x.payload])).sort();
const equal=(a,b)=>JSON.stringify(a)===JSON.stringify(b);
const hash=x=>typeof x==='string'&&/^[a-f0-9]{64}$/.test(x);
const safeSum=(...xs)=>{const n=xs.reduce((a,b)=>a+b,0);if(!xs.every(nonneg)||!nonneg(n))fail('CAPACITY_INPUT_INVALID');return n;};
export function preparePreflight(input){
 const p=integratedPlan(input),r=prepareRemote(input),d=prepareDrive({first:input.first,second:input.second,remotePlan:r,primary:input.primary,backup:input.backup,review:input.attachmentReview??[]});
 if(p.identity.sourceSha256!==r.sourceSha256||d.sourceSha256!==r.sourceSha256||d.remotePlanSha256!==r.planSha256||d.attachmentPlanSha256!==p.files.planSha256)fail('CROSS_PLAN_DRIFT');
 const records=r.units.filter(u=>u.kind==='record').map(u=>u.payload.remote);
 const bytes=r.units.reduce((n,u)=>safeSum(n,Buffer.byteLength(JSON.stringify(u.payload),'utf8')),0);
 const source=compareCaptures(input.first,input.second);
 const excludedIds=[...new Set([ROOT,...Object.values(SOURCES).map(s=>s.book),...d.entries.flatMap(e=>[e.id,...(e.metadata?.parents??[])]),...(input.additionalLegacyRoots??[])])].sort();
 if(!excludedIds.every(id))fail('INVALID_LEGACY_ROOT');
 const body={sourceSha256:r.sourceSha256,d1PlanSha256:r.planSha256,drivePlanSha256:d.planSha256,scopeSha256:digest(excludedIds),identity:r.identity,destinations:d.destinations};
 const summary={...p.records.counts,remoteCandidates:records.filter(x=>x.disposition==='candidate').length,remoteBlocked:records.filter(x=>x.disposition==='blocked').length,files:p.files.summary,unreviewedRuntimeFiles:d.entries.filter(e=>e.disposition==='runtime_candidate'&&!d.links.some(l=>l.fileKey===e.key)).length,associationProposals:d.links.filter(x=>x.decision==='associate').length,units:r.units.length,oversizedUnits:r.units.filter(u=>Buffer.byteLength(JSON.stringify(u.payload),'utf8')>128*1024).length,payloadBytes:bytes};
 return {binding:{...body,sha256:digest(body)},summary,excludedIds,drive:d,source,probe:input.probe};
}
export async function readTarget(client){await client.verifyIdentity();const q=await client.batch([{sql:"SELECT name,sql FROM sqlite_schema WHERE name GLOB 'p07_remote_*' AND sql IS NOT NULL ORDER BY name",params:[]}]);if(q.length!==1||q[0].success!==true||!Array.isArray(q[0].results)||q[0].results.length)fail('QUARANTINE_TARGET_NOT_EMPTY');const a=await client.batch([{sql,params:[]}]);const b=await client.batch([{sql,params:[]}]);if(inspect(a,contract).schema_status!=='PASS'||inspect(b,contract).schema_status!=='PASS'||!equal(stableRows(a),stableRows(b)))fail('TARGET_UNSTABLE_OR_SCHEMA_DRIFT');return b;}
function ownerOnly(m,account){return m?.trashed===false&&!m.driveId&&equal(m.owners?.map(x=>x.permissionId),[account])&&m.permissions?.length===1&&m.permissions[0].id===account&&m.permissions[0].type==='user'&&m.permissions[0].role==='owner'&&m.permissions[0].deleted!==true;}
// Require a continuous private My Drive chain to the account's actual root, not merely a folder name.
export async function checkDestination(ad,p,excluded){
 if(await ad.account()!==p.account)fail('DESTINATION_ACCOUNT_MISMATCH');const root=await ad.root();if(!id(root))fail('ROOT_UNVERIFIED');const seen=new Set();let next=p.folder;
 while(true){if(!id(next)||excluded.includes(next)||seen.has(next)||seen.size>=64)fail('DESTINATION_ANCESTRY_BLOCKED');seen.add(next);const m=await ad.metadata(next);if(m?.id!==next||m.mimeType!==FOLDER||!ownerOnly(m,p.account))fail('DESTINATION_ANCESTRY_UNVERIFIED');
 if(next===p.folder&&(!equal(m.parents,[p.parent])||m.capabilities?.canAddChildren!==true))fail('DESTINATION_FOLDER_MISMATCH');
 if(next===root){if((m.parents??[]).length!==0)fail('ROOT_PARENT_UNEXPECTED');break;}if(m.parents?.length!==1)fail('ANCESTRY_INCOMPLETE');next=m.parents[0];}
 let page=null;const cursors=new Set();do{const r=await ad.list(p.folder,page);if(r.incomplete||!Array.isArray(r.ids)||r.ids.length)fail('DESTINATION_NOT_EMPTY_OR_INCOMPLETE');page=r.next??null;if(page&&(cursors.has(page)||cursors.size>=100))fail('DESTINATION_LIST_LOOP');if(page)cursors.add(page);}while(page);
 return {account:p.account,folder:p.folder,ancestry:[...seen],quota:await ad.quota()};
}
export function capacityReport(summary,primary,backup,d1){
 const required=summary.files.knownBytes;const reserve=64*1024*1024; // conservative explicit policy, not a provider limit
 const drive=q=>{if(!q||!nonneg(q.limit)||!nonneg(q.usage)||q.usage>q.limit)return {status:'NOT_VERIFIED'};const need=safeSum(required,reserve);return {status:q.limit-q.usage>=need?'ESTIMATE_FITS':'BLOCKED',required:need,available:q.limit-q.usage};};
 let db={status:'NOT_VERIFIED'};
 if(d1&&['usedBytes','growthBytes','limitBytes','readRemaining','writeRemaining','requestsRemaining','readEstimate','writeEstimate','requestEstimate'].every(k=>nonneg(d1[k]))){
  const projected=safeSum(d1.usedBytes,d1.growthBytes);const ceiling=Math.min(d1.limitBytes,500_000_000);
  db={status:d1.growthBytes>=summary.payloadBytes&&projected<=ceiling&&d1.readEstimate>0&&d1.writeEstimate>0&&d1.requestEstimate>0&&d1.readRemaining>=d1.readEstimate&&d1.writeRemaining>=d1.writeEstimate&&d1.requestsRemaining>=d1.requestEstimate?'ESTIMATE_FITS':'BLOCKED',projected,ceiling};}
 const p=drive(primary),b=drive(backup);return {status:summary.files.unknownSizes||[p,b,db].some(x=>x.status!=='ESTIMATE_FITS')?'BLOCKED':'ESTIMATE_FITS',primary:p,backup:b,d1:db,reservePerDrive:reserve};
}
// Evidence records are operator attestations, never automated proof or signed approvals.
const requiredEvidence=['freshSourceCapture','completeLegacyScope','devBindingIsolation','zeroCostAndQuotaEstimates','sourceStatusTimestampExcelDecisions','attachmentDecisions','independentBackupAndRestore','windowsPrivateWorkspace'];
export function assess(p,{target=null,primary=null,backup=null,d1Quota=null,evidence={},now=Date.now()}={}){
 const gates={};const set=(k,pass)=>gates[k]=pass?'PASS':'BLOCKED';
 set('targetProbe',!!target&&inspect(target,contract).schema_status==='PASS'&&equal(stableRows(target),stableRows(p.probe)));
 const scope=(x,role)=>x?.account===p.binding.destinations[role].account&&x.folder===p.binding.destinations[role].folder&&Array.isArray(x.ancestry)&&x.ancestry[0]===x.folder&&x.ancestry.length>=2&&x.ancestry[1]===p.binding.destinations[role].parent&&x.ancestry.every(y=>id(y)&&!p.excludedIds.includes(y))&&new Set(x.ancestry).size===x.ancestry.length;
 set('destinationScope',scope(primary,'primary')&&scope(backup,'backup')&&!primary.ancestry.some(x=>backup.ancestry.includes(x)));
 const cap=capacityReport(p.summary,primary?.quota,backup?.quota,d1Quota);set('capacityEstimate',cap.status==='ESTIMATE_FITS');
 for(const key of requiredEvidence){const x=evidence[key];const age=now-x?.observedAtMs;gates[key]=x?.bindingSha256===p.binding.sha256&&hash(x.artifactSha256)&&Number.isSafeInteger(x.observedAtMs)&&age>=0&&age<=24*60*60*1000&&x.accepted===true?'ATTESTED_NOT_INDEPENDENTLY_VERIFIED':'NOT_VERIFIED';}
 set('unitSize',p.summary.oversizedUnits===0);
 set('recordExceptions',p.summary.remoteBlocked===0&&p.summary.unresolvedExcel===0&&p.summary.excelProposals===0);
 set('attachmentExceptions',p.summary.files.blocked===0&&p.summary.files.unparsed===0&&p.summary.unreviewedRuntimeFiles===0);
 gates.sourceCopyAccess='NOT_VERIFIED';gates.driveDailyTransferQuota='NOT_VERIFIED';gates.operationalActivation='NOT_IMPLEMENTED';gates.ownerAuthorization='NOT_OBTAINED_BY_TOOL';gates.liveWriteTransport='DISABLED';
 return {version:1,bindingSha256:p.binding.sha256,summary:p.summary,gates,capacity:cap,status:'BLOCKED_NO_LIVE_IMPORT',remoteWrites:0};
}
export function driveReadOnlyPreflight(token,fetchImpl=fetch){
 const base=googleDestinationReadOnly({token,fetchImpl});async function get(path,fields){const u=new URL('https://www.googleapis.com/drive/v3/'+path);u.searchParams.set('fields',fields);const r=await fetchImpl(u,{method:'GET',headers:{Authorization:'Bearer '+token},redirect:'error',signal:AbortSignal.timeout(30000)});if(!r.ok)fail('DRIVE_PREFLIGHT_READ_FAILED');return r.json();}
 return {...base,async root(){return (await get('files/root','id')).id;},async quota(){const x=(await get('about','storageQuota')).storageQuota;const parse=v=>typeof v==='string'&&/^\d+$/.test(v)&&nonneg(Number(v))?Number(v):null;return {limit:parse(x?.limit),usage:parse(x?.usage)};}};
}
export function d1ReadOnlyPreflight(identity,token,fetchImpl=fetch){return createCloudflareD1({identity,token,fetchImpl});}
