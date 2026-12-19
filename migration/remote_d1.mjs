// P07_11A: isolated DEV quarantine import. No operational hr_* mutations.
import {readFileSync} from 'node:fs';
import {createHash} from 'node:crypto';
import {digest} from './source_snapshot.mjs';
import {planImport,rehearsalId} from './import_plan.mjs';
import {checkConfig,inspect,DEV_ID} from './target_check.mjs';
const load=f=>JSON.parse(readFileSync(new URL(f,import.meta.url),'utf8'));
const contract=load('./target_contract.json'), config=load('../wrangler.dev.json');
const probeSQL=readFileSync(new URL('./target_probe.sql',import.meta.url),'utf8').trim().replace(/;$/,'');
const NAME='ali-baba-hr-v050-dev', fail=code=>{throw Error(code)}, bytes=s=>Buffer.byteLength(s,'utf8');
const HEX=/^[a-f0-9]{64}$/, ACCOUNT=/^[a-f0-9]{32}$/;
export const schema=[
 `CREATE TABLE p07_remote_run (id INTEGER PRIMARY KEY CHECK(id=1), account_id TEXT NOT NULL, database_id TEXT NOT NULL, plan_sha256 TEXT NOT NULL, source_sha256 TEXT NOT NULL, target_sha256 TEXT NOT NULL, unit_count INTEGER NOT NULL CHECK(unit_count>=0), next_index INTEGER NOT NULL CHECK(next_index BETWEEN 0 AND unit_count), mode TEXT NOT NULL CHECK(mode='QUARANTINE_ONLY'))`,
 `CREATE TABLE p07_remote_units (ordinal INTEGER PRIMARY KEY CHECK(ordinal>=0), unit_key TEXT NOT NULL UNIQUE, kind TEXT NOT NULL, payload_sha256 TEXT NOT NULL CHECK(length(payload_sha256)=64), payload_json TEXT NOT NULL CHECK(json_valid(payload_json)))`,
 `CREATE TABLE p07_remote_records (source_key TEXT PRIMARY KEY NOT NULL, unit_key TEXT NOT NULL UNIQUE REFERENCES p07_remote_units(unit_key), record_sha256 TEXT NOT NULL, source_kind TEXT NOT NULL, original_status_json TEXT NOT NULL CHECK(json_valid(original_status_json)), disposition TEXT NOT NULL CHECK(disposition IN ('candidate','blocked','tombstone')), candidate_id TEXT UNIQUE, semantics_json TEXT NOT NULL CHECK(json_valid(semantics_json)), CHECK((disposition='candidate')=(candidate_id IS NOT NULL)))`,
 `CREATE TABLE p07_remote_guard (id INTEGER PRIMARY KEY CHECK(id=1), ok INTEGER NOT NULL CHECK(ok=1))`
];
const schemaRows=schema.map(sql=>({name:sql.split(' ')[2],sql})).sort((a,b)=>a.name.localeCompare(b.name));
const q=(sql,...params)=>({sql,params:params.map(String)});
const schemaQuery=q("SELECT name,sql FROM sqlite_schema WHERE name GLOB 'p07_remote_*' AND sql IS NOT NULL ORDER BY name");
const stateQuery=q('SELECT * FROM p07_remote_run WHERE id=1');
const countQuery=q('SELECT (SELECT COUNT(*) FROM p07_remote_units) AS units,(SELECT COUNT(*) FROM p07_remote_records) AS records,(SELECT COUNT(*) FROM p07_remote_guard) AS guards');
const canonical=x=>Array.isArray(x)?x.map(canonical):x!==null&&typeof x==='object'?Object.fromEntries(Object.keys(x).sort().map(k=>[k,canonical(x[k])])):x;
const compare=(a,b)=>a<b?-1:a>b?1:0;
const normalizeProbe=rows=>rows.map(r=>({kind:r.kind,payload:r.payload})).sort((a,b)=>compare(JSON.stringify(a),JSON.stringify(b)));
const same=(a,b)=>JSON.stringify(canonical(a))===JSON.stringify(canonical(b));
function validIdentity(identity){checkConfig(config);if(!identity||!ACCOUNT.test(identity.accountId)||identity.databaseId!==DEV_ID||identity.databaseName!==NAME)fail('DEV_IDENTITY_MISMATCH');}
// Public REST transport is read-only in this checkpoint. No credential creation, no automatic retry.
// A later P07_11C release must explicitly enable the writer after isolation/backup/quota/owner gates.
export function createCloudflareD1({identity,token,fetchImpl=fetch}){
 validIdentity(identity);if(typeof token!=='string'||!token.trim())fail('PRIVATE_TOKEN_REQUIRED');
 const base=`https://api.cloudflare.com/client/v4/accounts/${identity.accountId}/d1/database/${DEV_ID}`;
 async function request(url,body){let response,data;try{response=await fetchImpl(url,{method:body?'POST':'GET',redirect:'error',headers:{Authorization:`Bearer ${token}`,'Content-Type':'application/json'},...(body?{body:JSON.stringify(body)}:{}),signal:AbortSignal.timeout(30000)});data=await response.json();}catch{fail('D1_RESPONSE_UNKNOWN_STOP');}if(!response.ok||data?.success!==true||!Array.isArray(data.errors)||data.errors.length)fail('D1_REQUEST_REJECTED_STOP');return data.result;}
 async function verifyIdentity(){const r=await request(base);if(r?.uuid!==DEV_ID||r?.name!==NAME)fail('REMOTE_DEV_IDENTITY_MISMATCH');return {...identity};}
 // REST batch wire format is implemented; writes remain hard-disabled, not controlled by an env flag.
 const writeReleaseApproved=false;
 async function batch(statements){
  checkBatch(statements);
  const safeRead=statements.every(s=>[q(probeSQL),schemaQuery,stateQuery,countQuery,q('SELECT COUNT(*) AS n FROM p07_remote_records r JOIN hr_applications a ON a.id=r.candidate_id')].some(x=>same(s,x))||(
   [ 'SELECT * FROM p07_remote_units WHERE ordinal>=? AND ordinal<? ORDER BY ordinal', 'SELECT r.* FROM p07_remote_records r JOIN p07_remote_units u ON u.unit_key=r.unit_key WHERE u.ordinal>=? AND u.ordinal<? ORDER BY u.ordinal'].includes(s.sql)&&s.params.length===2&&s.params.every(p=>/^\d+$/.test(p))&&Number(s.params[1])-Number(s.params[0])<=10&&Number(s.params[1])>=Number(s.params[0])));
  if(!safeRead&&!writeReleaseApproved)fail('REMOTE_WRITE_DISABLED_P07_11C');
  await verifyIdentity();
  const r=await request(base+'/query',{batch:statements});return validateResults(r,statements.length);
 }

 return Object.freeze({verifyIdentity,batch});
}
function validateResults(r,n){if(!Array.isArray(r)||r.length!==n||r.some(x=>x?.success!==true||!Array.isArray(x.results)))fail('D1_BATCH_UNVERIFIED_STOP');return r;}
// Convert proposals to quarantine records; never mislabel historical requests as manual.
function semantics(r){const original=r.source.chain?.latest??null;const status=original?.state??null;
 const issues=[...r.issues];if(status==='hired'&&!issues.includes('STATUS_REVIEW'))issues.push('STATUS_REVIEW');
 // Any existing lifecycle/history beyond simple proposal is retained without synthesizing runtime events.
 const lifecycle=original?Object.fromEntries(['meeting','trainingStart','trainingEnd','trainingReview','trainingStopped','archivedAt','archiveReason','autoArchivePaused','history','trainingHistory','decisionDate','start','salary','reason','expected','evaluation'].filter(k=>Object.hasOwn(original,k)).map(k=>[k,original[k]])):{};
 const disposition=r.disposition==='tombstone'?'tombstone':issues.length||r.disposition!=='rehearsed'?'blocked':'candidate';
 const id=disposition==='candidate'?rehearsalId('application',r.source.sourceKey):null;
 return {sourceKey:r.source.sourceKey,sourceKind:r.source.sourceKey.split(':')[0],originalStatus:status,disposition,candidateId:id,issues,sourceLabel:'legacy:'+r.source.sourceKey.split(':')[0],operationalSource:null,operationalStatus:null,proposedStatus:r.proposal?.status??null,lifecycle,activation:'BLOCKED_PENDING_OPERATIONAL_SEMANTICS'};
}
export function prepareRemote({first,second,probe,resume,timestamps,identity}){
 validIdentity(identity);if(createHash('sha256').update(readFileSync(new URL('../cloudflare/p05_backend.mjs',import.meta.url))).digest('hex')!==contract.source_sha256)fail('SOURCE_CONTRACT_MISMATCH');
 const plan=planImport({first,second,probe,resume,timestamps}), report=inspect(probe,contract);
 const targetRows=normalizeProbe(probe[0].results);const targetSha256=digest(targetRows);
 const units=plan.units.map(u=>{let payload=u.payload;if(u.kind==='record')payload={...payload,remote:semantics(payload)};if(u.kind==='excel_proposal')payload={...payload,remoteDisposition:payload.decision==='propose_link'?'LINK_CANDIDATE_ONLY':payload.decision==='propose_separate'?'SEPARATE_CANDIDATE_ONLY':'UNRESOLVED',activation:'REVIEW_REQUIRED_NO_MERGE_OR_NEW_APPLICATION'};return {...u,payload,payload_sha256:digest(payload)};});
 const body={version:1,mode:'QUARANTINE_ONLY',liveGate:'BLOCKED_NO_REMOTE_WRITE',identity:{...identity},sourceSha256:plan.sourceSha256,sourcePlanSha256:plan.planSha256,targetSha256,catalogSha256:report.catalog_sha256,targetRows,units};
 return {...body,planSha256:digest(body)};
}
function verifyPlan(plan){const {planSha256,...body}=plan;validIdentity(body.identity);if(body.version!==1||body.mode!=='QUARANTINE_ONLY'||body.liveGate!=='BLOCKED_NO_REMOTE_WRITE'||!HEX.test(body.sourceSha256)||digest(body)!==planSha256||digest(body.targetRows)!==body.targetSha256||!Array.isArray(body.units)||new Set(body.units.map(u=>u.unit_key)).size!==body.units.length||body.units.some(u=>digest(u.payload)!==u.payload_sha256))fail('INVALID_REMOTE_PLAN');if(inspect([{success:true,results:body.targetRows}],contract).schema_status!=='PASS')fail('INVALID_TARGET_CONTRACT');for(const u of body.units){if(bytes(JSON.stringify(u.payload))>128*1024)fail('UNIT_TOO_LARGE_STOP_NO_TRUNCATION');if(u.kind==='excel_proposal'){const e=u.payload;const want=e.decision==='propose_link'?'LINK_CANDIDATE_ONLY':e.decision==='propose_separate'?'SEPARATE_CANDIDATE_ONLY':'UNRESOLVED';if(e.remoteDisposition!==want||e.activation!=='REVIEW_REQUIRED_NO_MERGE_OR_NEW_APPLICATION')fail('INVALID_EXCEL_SEMANTICS');}if(u.kind==='record'){const r=u.payload;const {remote,...original}=r;if(!same(remote,semantics(original)))fail('INVALID_SEMANTICS');}}}
const expectedRun=(p,next)=>({id:1,account_id:p.identity.accountId,database_id:DEV_ID,plan_sha256:p.planSha256,source_sha256:p.sourceSha256,target_sha256:p.targetSha256,unit_count:p.units.length,next_index:next,mode:p.mode});
const recordValues=u=>{const r=u.payload.remote;return [r.sourceKey,u.unit_key,u.payload.source.sourceSha256,r.sourceKind,JSON.stringify(r.originalStatus),r.disposition,r.candidateId,JSON.stringify(r)];};
const recordRow=u=>Object.fromEntries(['source_key','unit_key','record_sha256','source_kind','original_status_json','disposition','candidate_id','semantics_json'].map((k,i)=>[k,recordValues(u)[i]]));
const unitRow=(u,i)=>({ordinal:i,unit_key:u.unit_key,kind:u.kind,payload_sha256:u.payload_sha256,payload_json:JSON.stringify(u.payload)});
const recordCount=(p,n)=>p.units.slice(0,n).filter(u=>u.kind==='record').length;
// D1 REST batch is the transaction boundary. CHECK violation aborts a stale/concurrent batch.
// Compare full target probe within the same transaction, not only a previous network read.
const targetGuard=`NOT EXISTS(SELECT kind,payload FROM (${probeSQL}) EXCEPT SELECT json_extract(value,'$.kind'),json_extract(value,'$.payload') FROM json_each(?)) AND NOT EXISTS(SELECT json_extract(value,'$.kind'),json_extract(value,'$.payload') FROM json_each(?) EXCEPT SELECT kind,payload FROM (${probeSQL}))`;
function guard(plan,next){const t=JSON.stringify(plan.targetRows),s=JSON.stringify(schemaRows),run=expectedRun(plan,next);return q(`INSERT INTO p07_remote_guard(id,ok) SELECT 1,CASE WHEN ${targetGuard} AND NOT EXISTS(SELECT name,sql FROM sqlite_schema WHERE name GLOB 'p07_remote_*' AND sql IS NOT NULL EXCEPT SELECT json_extract(value,'$.name'),json_extract(value,'$.sql') FROM json_each(?)) AND NOT EXISTS(SELECT json_extract(value,'$.name'),json_extract(value,'$.sql') FROM json_each(?) EXCEPT SELECT name,sql FROM sqlite_schema WHERE name GLOB 'p07_remote_*' AND sql IS NOT NULL) AND EXISTS(SELECT 1 FROM p07_remote_run WHERE id=1 AND account_id=? AND database_id=? AND plan_sha256=? AND source_sha256=? AND target_sha256=? AND unit_count=? AND next_index=? AND mode=?) AND (SELECT COUNT(*) FROM p07_remote_units)=CAST(? AS INTEGER) AND (SELECT COUNT(*) FROM p07_remote_records)=CAST(? AS INTEGER) AND NOT EXISTS(SELECT 1 FROM p07_remote_records r JOIN hr_applications a ON a.id=r.candidate_id) THEN 1 ELSE 0 END`,t,t,s,s,run.account_id,run.database_id,run.plan_sha256,run.source_sha256,run.target_sha256,run.unit_count,next,run.mode,next,recordCount(plan,next));}
const unguard=q('DELETE FROM p07_remote_guard WHERE id=1');
function initialize(p){const r=expectedRun(p,0);return [...schema.map(sql=>q(sql)),q('INSERT INTO p07_remote_run VALUES(?,?,?,?,?,?,?,?,?)',...Object.values(r)),guard(p,0),unguard];}
function statements(p,start,end){const result=[guard(p,start)];for(let i=start;i<end;i++){const u=p.units[i];result.push(q('INSERT INTO p07_remote_units VALUES(?,?,?,?,?)',...Object.values(unitRow(u,i))));if(u.kind==='record'){const v=recordValues(u);if(v[6]!==null){result.push(q('INSERT INTO p07_remote_records SELECT ?,?,?,?,?,?,?,? WHERE NOT EXISTS(SELECT 1 FROM hr_applications WHERE id=?)',...v,v[6])); // final guard enforces record count even if collision suppressed insert
 }else result.push(q('INSERT INTO p07_remote_records VALUES(?,?,?,?,?,?,NULL,?)',...v.slice(0,6),v[7]));}}
 result.push(q('UPDATE p07_remote_run SET next_index=? WHERE id=1 AND next_index=?',end,start),unguard,guard(p,end),unguard);return result;}
function checkBatch(statements){if(!Array.isArray(statements)||statements.length<1||statements.length>50||bytes(JSON.stringify({batch:statements}))>512*1024||statements.some(s=>typeof s.sql!=='string'||!Array.isArray(s.params)||s.params.length>100||s.params.some(p=>typeof p!=='string')||bytes(s.sql)>90*1024))fail('BATCH_LIMIT_STOP');}
async function call(client,statements){checkBatch(statements);let r;try{r=await client.batch(statements);}catch{fail('D1_BATCH_FAILED_OR_UNKNOWN_STOP_REVERIFY');}return validateResults(r,statements.length);}
async function verify(client,p){const r=await call(client,[q(probeSQL),schemaQuery,stateQuery,countQuery]);if(!same(normalizeProbe(r[0].results),p.targetRows))fail('TARGET_DRIFT');if(!same(r[1].results,schemaRows))fail('REMOTE_SCHEMA_DRIFT');const state=r[2].results[0],n=state?.next_index;if(r[2].results.length!==1||!Number.isSafeInteger(n)||n<0||n>p.units.length||!same(state,expectedRun(p,n)))fail('REMOTE_RESUME_MISMATCH');if(!same(r[3].results,[{units:n,records:recordCount(p,n),guards:0}]))fail('REMOTE_COUNT_DRIFT');
 for(let i=0;i<n;i+=10){const end=Math.min(n,i+10);const rr=await call(client,[q('SELECT * FROM p07_remote_units WHERE ordinal>=? AND ordinal<? ORDER BY ordinal',i,end),q('SELECT r.* FROM p07_remote_records r JOIN p07_remote_units u ON u.unit_key=r.unit_key WHERE u.ordinal>=? AND u.ordinal<? ORDER BY u.ordinal',i,end)]);const slice=p.units.slice(i,end);if(!same(rr[0].results,slice.map((u,j)=>unitRow(u,i+j)))||!same(rr[1].results,slice.filter(u=>u.kind==='record').map(recordRow)))fail('REMOTE_CONTENT_DRIFT');}
 const last=await call(client,[stateQuery,q('SELECT COUNT(*) AS n FROM p07_remote_records r JOIN hr_applications a ON a.id=r.candidate_id'),q(probeSQL),schemaQuery,countQuery]);if(!same(last[0].results,[state])||last[1].results[0]?.n!==0||!same(normalizeProbe(last[2].results),p.targetRows)||!same(last[3].results,schemaRows)||!same(last[4].results,r[3].results))fail('REMOTE_CONCURRENT_OR_COLLISION');return n;}
// Synthetic harness only: real REST transport refuses every write, even if passed here.
// Do not substitute a live transport before the P07_11C approval gate.
export async function rehearseRemoteAdapter(client,p,{batchSize=8,maxBatches=Infinity}={}){
 verifyPlan(p);if(!Number.isInteger(batchSize)||batchSize<1||batchSize>12||!(maxBatches===Infinity||Number.isInteger(maxBatches)&&maxBatches>=0))fail('INVALID_BATCH_LIMIT');
 const actual=await client.verifyIdentity();if(!same(actual,p.identity))fail('REMOTE_IDENTITY_MISMATCH');
 const initial=await call(client,[q(probeSQL),schemaQuery]);if(!same(normalizeProbe(initial[0].results),p.targetRows))fail('TARGET_DRIFT');if(initial[1].results.length===0)await call(client,initialize(p));else if(!same(initial[1].results,schemaRows))fail('REMOTE_SCHEMA_DRIFT');
 let n=await verify(client,p),batches=0;while(n<p.units.length&&batches<maxBatches){let end=Math.min(n+batchSize,p.units.length);while(end>n+1&&bytes(JSON.stringify({batch:statements(p,n,end)}))>512*1024)end--;await call(client,statements(p,n,end));n=end;batches++;}
 n=await verify(client,p);return {mode:p.mode,status:n===p.units.length?'QUARANTINE_COMPLETE':'QUARANTINE_PARTIAL',unitsCommitted:n,totalUnits:p.units.length,candidates:p.units.slice(0,n).filter(u=>u.payload.remote?.disposition==='candidate').length,blocked:p.units.slice(0,n).filter(u=>u.payload.remote?.disposition==='blocked').length,tombstones:p.units.slice(0,n).filter(u=>u.payload.remote?.disposition==='tombstone').length,operationalWrites:0,liveGate:p.liveGate};
}
