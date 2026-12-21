// Authenticated OWNER-only P07 review and explicit, idempotent restore into the normal applicants list.
import {schema,schemaDigest,version} from './historical_schema.mjs';
const reply=(body,status=200)=>new Response(JSON.stringify(body),{status,headers:{'Content-Type':'application/json; charset=utf-8','Cache-Control':'no-store','X-Content-Type-Options':'nosniff','Referrer-Policy':'no-referrer'}});
const fields=`r.id,r.source_label,r.original_status_json,r.proposed_status,r.disposition,r.created_at_ms,r.updated_at_ms, json_extract(u.payload_json,'$.proposal.full_name') AS full_name,(SELECT COUNT(*) FROM p07_runtime_links l WHERE l.record_id=r.id) AS pending_attachments`;
const joins=` FROM p07_runtime_records r JOIN p07_remote_units u ON u.unit_key=r.unit_key AND u.payload_sha256=r.payload_sha256 JOIN p07_remote_records s ON s.source_key=r.source_key AND s.unit_key=r.unit_key`;
const eligible=`r.disposition<>'preserve_tombstone' AND s.disposition<>'tombstone'`;
const safeRow=r=>({id:r.id,source:r.source_label,original_status:JSON.parse(r.original_status_json),proposed_status:r.proposed_status,disposition:r.disposition,created_at_ms:r.created_at_ms,updated_at_ms:r.updated_at_ms,full_name:typeof r.full_name==='string'?r.full_name:null,pending_attachments:r.pending_attachments});
const groups={data_entry:{en:'Data entry',ar:'إدخال بيانات'},marketing:{en:'Marketing',ar:'تسويق'},accounting:{en:'Accounting',ar:'محاسبة'},management:{en:'Management',ar:'إدارة'},cashier:{en:'Cashier',ar:'كاشير'},procurement:{en:'Procurement',ar:'مشتريات'},warehouse:{en:'Warehouse',ar:'مستودع'},sales:{en:'Sales',ar:'مبيعات'},fresh_food:{en:'Fresh food',ar:'أغذية طازجة'},human_resources:{en:'Human resources',ar:'موارد بشرية'},events:{en:'Events',ar:'فعاليات'},other:{en:'Other',ar:'أخرى'}};
const labels=new Map([
 ['Data Entry | ادخال بيانات','data_entry'],['data','data_entry'],
 ['Marketing | تسويق','marketing'],['market','marketing'],
 ['Accounting | محاسبة','accounting'],
 ['Manager/Supervisor | مدير','management'],['manager','management'],
 ['Cashier | كاشير','cashier'],['cash','cashier'],
 ['Procurement/Purchasing | المشتريات','procurement'],['buy','procurement'],
 ['Warehouse | المستودع','warehouse'],['warehouse','warehouse'],
 ['sales','sales'],
 ['Fresh Food (frifge, meats, vegetables) | الأغذية الطازجة(قسم البرادات-لحوم-خضار)','fresh_food'],['fresh','fresh_food'],
 ['موارد بشرية | Human Resources (HR)','human_resources'],
 ['Events | الفعاليات','events'],['events','events'],['other','other'],
]);
export function classifyJobLabel(label){const key=labels.get(label);if(!key)throw Error('UNKNOWN_JOB_LABEL');return {key,...groups[key]};}
const restoreScope='p07_restore';
const restoreStatus=new Set(['new','review','hold','interview','approved','rejected']);
async function classificationSummary(db){const rows=(await db.prepare('SELECT original_job,count(*) AS n FROM p07_trial_records WHERE deleted=0 GROUP BY original_job ORDER BY original_job').all()).results;const counts={},families=new Set();let total=0;for(const r of rows){const f=classifyJobLabel(r.original_job);families.add(f.key);counts[f.key]=(counts[f.key]??0)+r.n;total+=r.n;}if(total!==474||rows.length!==20||families.size!==12)throw Error('JOB_CLASSIFICATION_INCOMPLETE');return counts;}
const hex=bytes=>[...new Uint8Array(bytes)].map(x=>x.toString(16).padStart(2,'0')).join('');
function jsonStringEnd(b,start){for(let i=start+1;i<b.length;i++){if(b[i]===92){i++;continue}if(b[i]===34)return i+1;}throw Error('HISTORY_SECTION_JSON');}
function jsonValueEnd(b,start){const first=b[start];if(first===34)return jsonStringEnd(b,start);if(first===91||first===123){const stack=[first===91?93:125];for(let i=start+1;i<b.length;i++){const c=b[i];if(c===34){i=jsonStringEnd(b,i)-1;continue}if(c===91)stack.push(93);else if(c===123)stack.push(125);else if(c===93||c===125){if(stack.pop()!==c)throw Error('HISTORY_SECTION_JSON');if(!stack.length)return i+1;}}throw Error('HISTORY_SECTION_JSON');}let i=start;while(i<b.length&&b[i]!==44&&b[i]!==93&&b[i]!==125&&b[i]!==32&&b[i]!==10&&b[i]!==13&&b[i]!==9)i++;return i;}
function topLevelArray(b,key){let i=0;const ws=()=>{while(i<b.length&&(b[i]===32||b[i]===10||b[i]===13||b[i]===9))i++;};ws();if(b[i++]!==123)throw Error('HISTORY_SECTION_JSON');const decoder=new TextDecoder('utf-8',{fatal:true});while(i<b.length){ws();if(b[i]===125)break;if(b[i]!==34)throw Error('HISTORY_SECTION_JSON');const end=jsonStringEnd(b,i);let name;try{name=JSON.parse(decoder.decode(b.subarray(i,end)))}catch{throw Error('HISTORY_SECTION_JSON')}i=end;ws();if(b[i++]!==58)throw Error('HISTORY_SECTION_JSON');ws();if(name===key){if(b[i]!==91)throw Error('EXCEL_SECTION_INVALID');const endArray=jsonValueEnd(b,i);try{const value=JSON.parse(decoder.decode(b.subarray(i,endArray)));if(!Array.isArray(value))throw Error('EXCEL_SECTION_INVALID');return value}catch(e){if(e?.message==='EXCEL_SECTION_INVALID')throw e;throw Error('HISTORY_SECTION_JSON')}}i=jsonValueEnd(b,i);ws();if(b[i]===44)i++;else if(b[i]!==125)throw Error('HISTORY_SECTION_JSON');}throw Error('EXCEL_SECTION_INVALID');}
async function readSectionArray(db,name,property){const meta=await db.prepare('SELECT bytes,sha256,chunk_count FROM p07_trial_sections WHERE section=?').bind(name).first();if(!meta||!Number.isSafeInteger(meta.bytes)||meta.bytes<0||meta.bytes>32*1024*1024||!Number.isSafeInteger(meta.chunk_count)||meta.chunk_count<1)throw Error('HISTORY_SECTION_INVALID');const rows=(await db.prepare('SELECT ordinal,content_b64,sha256 FROM p07_trial_chunks WHERE section=? ORDER BY ordinal').bind(name).all()).results;if(rows.length!==meta.chunk_count)throw Error('HISTORY_SECTION_INCOMPLETE');const all=new Uint8Array(meta.bytes);let offset=0;for(let i=0;i<rows.length;i++){const r=rows[i];if(r.ordinal!==i||typeof r.content_b64!=='string'||!/^[a-f0-9]{64}$/.test(r.sha256))throw Error('HISTORY_CHUNK_INVALID');let raw;try{raw=atob(r.content_b64)}catch{throw Error('HISTORY_CHUNK_INVALID')}const b=Uint8Array.from(raw,c=>c.charCodeAt(0));if(await hex(await crypto.subtle.digest('SHA-256',b))!==r.sha256)throw Error('HISTORY_CHUNK_HASH');if(offset+b.length>all.length)throw Error('HISTORY_SECTION_SIZE');all.set(b,offset);offset+=b.length;}if(offset!==meta.bytes)throw Error('HISTORY_SECTION_SIZE');if(await hex(await crypto.subtle.digest('SHA-256',all))!==meta.sha256)throw Error('HISTORY_SECTION_HASH');return topLevelArray(all,property);}
async function trialExcel(db){const items=await readSectionArray(db,'review','items');const cases=items.filter(x=>x?.detail?.type==='excel_review');if(cases.length!==41)throw Error('EXCEL_CASE_COUNT');const ids=[...new Set(cases.flatMap(x=>Array.isArray(x.detail.candidates)?x.detail.candidates.map(c=>c.recordId):[]))];if(ids.length>100||ids.some(x=>typeof x!=='string'||!/^[a-f0-9]{64}$/.test(x)))throw Error('EXCEL_CANDIDATE_KEYS');let rows=[];if(ids.length){const marks=ids.map(()=>'?').join(',');rows=(await db.prepare(`SELECT id,full_name,phone,email,original_job,original_state_json FROM p07_trial_records WHERE deleted=0 AND id IN (${marks})`).bind(...ids).all()).results;}const found=new Map(rows.map(x=>[x.id,x]));return cases.map(x=>({review_id:x.reviewId,row:x.detail.row,reason:String(x.detail.raw?.[16]??''),legacy_row:x.detail.raw,candidates:(x.detail.candidates??[]).map(c=>{const r=found.get(c.recordId);return {id:c.recordId,match:c.match,record:r?{full_name:r.full_name,phone:r.phone,email:r.email,original_job:r.original_job,original_status:JSON.parse(r.original_state_json)}:null}})}));}
async function restoredIds(db,rows){const ids=rows.map(x=>x.id);if(!ids.length)return new Map();const found=(await db.prepare(`SELECT request_key,resource_id FROM hr_idempotency WHERE scope=? AND request_key IN (${ids.map(()=>'?').join(',')})`).bind(restoreScope,...ids).all()).results;return new Map(found.map(x=>[x.request_key,x.resource_id]));}
async function restoreP07(req,db,actorUserId){
 if(req.headers.get('Origin')!=='https://ali-baba-hr-v050-dev.alibabasupermarket13.workers.dev')throw Error('INVALID_REQUEST_ORIGIN');
 const raw=await req.text();if(raw.length>32768)throw Error('RESTORE_REQUEST_TOO_LARGE');const form=new URLSearchParams(raw);if([...form.keys()].length!==1||form.getAll('items').length!==1)throw Error('INVALID_RESTORE_REQUEST');
 let items;try{items=JSON.parse(form.get('items'))}catch{throw Error('INVALID_RESTORE_REQUEST')}
 if(!Array.isArray(items)||items.length<1||items.length>20)throw Error('INVALID_RESTORE_SELECTION');
 const ids=items.map(x=>x?.id),jobs=items.map(x=>x?.job_id);if(ids.some(x=>typeof x!=='string'||!/^[a-f0-9]{64}$/.test(x))||new Set(ids).size!==ids.length||jobs.some(x=>typeof x!=='string'||!/^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i.test(x)))throw Error('INVALID_RESTORE_SELECTION');
 for(const x of items)if(typeof x.phone!=='string'||x.phone.length>40||!/^[+0-9 ()-]+$/.test(x.phone)||x.phone.replace(/\D/g,'').length<3)throw Error('INVALID_CONTACT');
 const activation=await db.prepare("SELECT state FROM p07_activation_state WHERE id=1").first();if(activation?.state!=='complete')throw Error('P07_RESTORE_NOT_READY');
 const sources=(await db.prepare(`SELECT t.id,t.source_key,t.original_job,t.original_state_json,t.full_name,t.phone,t.email,o.status AS active_status FROM p07_trial_records t LEFT JOIN p07_operational_applications o ON o.id=t.id WHERE t.deleted=0 AND t.id IN (${ids.map(()=>'?').join(',')})`).bind(...ids).all()).results;
 if(sources.length!==ids.length)throw Error('RESTORE_SOURCE_NOT_FOUND');const byId=new Map(sources.map(x=>[x.id,x]));
 const allowedJobs=(await db.prepare(`SELECT j.id FROM hr_jobs j JOIN hr_departments d ON d.id=j.department_id WHERE j.enabled=1 AND d.enabled=1 AND substr(d.code,1,5)<>'test_' AND j.id IN (${jobs.map(()=>'?').join(',')})`).bind(...new Set(jobs)).all()).results;const jobSet=new Set(allowedJobs.map(x=>x.id));if(jobs.some(x=>!jobSet.has(x)))throw Error('RESTORE_JOB_UNAVAILABLE');
 const old=(await db.prepare(`SELECT request_key,resource_id FROM hr_idempotency WHERE scope=? AND request_key IN (${ids.map(()=>'?').join(',')})`).bind(restoreScope,...ids).all()).results;const oldMap=new Map(old.map(x=>[x.request_key,x.resource_id]));
 const now=Date.now(),plan=[];
 for(let i=0;i<items.length;i++){const x=items[i],r=byId.get(x.id);if(oldMap.has(x.id)){plan.push({source_id:x.id,application_id:oldMap.get(x.id),already_restored:true});continue;}if(typeof r.full_name!=='string'||r.full_name.trim().length<1||r.full_name.trim().length>160||typeof r.email==='string'&&r.email.length>254)throw Error('RESTORE_CONTACT_INVALID');const status=restoreStatus.has(r.active_status)?r.active_status:'new',applicationId=crypto.randomUUID(),eventId=crypto.randomUUID(),requestHash=await hex(await crypto.subtle.digest('SHA-256',new TextEncoder().encode(JSON.stringify([x.id,x.job_id,status,x.phone])))),detail=JSON.stringify({source_record_id:x.id,source_label:r.source_key.split(':')[0],original_job:r.original_job,original_status:JSON.parse(r.original_state_json),restored_status:status});plan.push({source_id:x.id,application_id:applicationId,already_restored:false,job_id:x.job_id,phone:x.phone,status,request_hash:requestHash,event_id:eventId,detail,source:r});}
 const writes=[];for(const p of plan){if(p.already_restored)continue;const r=p.source;
  writes.push(db.prepare(`INSERT INTO hr_applications(id,job_id,full_name,phone,email,source,status,created_at_ms,updated_at_ms) SELECT ?,?,?,?,?, 'manual',?,?,? WHERE EXISTS(SELECT 1 FROM hr_jobs j JOIN hr_departments d ON d.id=j.department_id WHERE j.id=? AND j.enabled=1 AND d.enabled=1 AND substr(d.code,1,5)<>'test_') AND NOT EXISTS(SELECT 1 FROM hr_idempotency WHERE scope=? AND request_key=?)`).bind(p.application_id,p.job_id,r.full_name,p.phone,r.email??'',p.status,now,now,p.job_id,restoreScope,p.source_id));
  writes.push(db.prepare(`INSERT INTO hr_audit_events(id,actor_user_id,action,entity_type,entity_id,occurred_at_ms,request_id,detail_json) SELECT ?,?,'application.p07_restore','application',?,?,?,? WHERE EXISTS(SELECT 1 FROM hr_applications WHERE id=?) AND NOT EXISTS(SELECT 1 FROM hr_idempotency WHERE scope=? AND request_key=?)`).bind(p.event_id,actorUserId,p.application_id,now,p.event_id,p.detail,p.application_id,restoreScope,p.source_id));
  writes.push(db.prepare(`INSERT INTO hr_application_workflow(application_id) SELECT ? WHERE EXISTS(SELECT 1 FROM hr_applications WHERE id=?) AND NOT EXISTS(SELECT 1 FROM hr_idempotency WHERE scope=? AND request_key=?)`).bind(p.application_id,p.application_id,restoreScope,p.source_id));
  writes.push(db.prepare(`INSERT INTO hr_idempotency(scope,request_key,request_hash,resource_id,created_at_ms) SELECT ?,?,?,?,? WHERE EXISTS(SELECT 1 FROM hr_applications WHERE id=?) AND EXISTS(SELECT 1 FROM hr_audit_events WHERE id=?) AND NOT EXISTS(SELECT 1 FROM hr_idempotency WHERE scope=? AND request_key=?)`).bind(restoreScope,p.source_id,p.request_hash,p.application_id,now,p.application_id,p.event_id,restoreScope,p.source_id));
 }
 if(writes.length)await db.batch(writes);
 const confirmed=(await db.prepare(`SELECT request_key,resource_id FROM hr_idempotency WHERE scope=? AND request_key IN (${ids.map(()=>'?').join(',')})`).bind(restoreScope,...ids).all()).results,confirmedMap=new Map(confirmed.map(x=>[x.request_key,x.resource_id]));
 if(confirmed.length!==ids.length)throw Error('RESTORE_NOT_CONFIRMED');
 return plan.map(p=>({source_id:p.source_id,application_id:confirmedMap.get(p.source_id),already_restored:p.already_restored||p.application_id!==confirmedMap.get(p.source_id)}));
}
async function readiness(db){
 const expected=schema.map(sql=>({name:sql.split(' ')[2],sql})).sort((a,b)=>a.name.localeCompare(b.name));
 const actual=(await db.prepare("SELECT name,sql FROM sqlite_schema WHERE name GLOB 'p07_runtime_*' AND sql IS NOT NULL ORDER BY name").all()).results;
 if(!actual.length)return false;
 if(actual.length!==expected.length||expected.some((x,i)=>x.name!==actual[i].name||x.sql!==actual[i].sql))throw Error('HISTORY_SCHEMA_MISMATCH');
 const r=await db.prepare('SELECT * FROM p07_runtime_release WHERE id=1').first();if(!r)return false;
 if(r.version!==version||r.schema_sha256!==await schemaDigest()||r.mode!=='REVIEW_ONLY')throw Error('HISTORY_VERSION_MISMATCH');
 const q=await db.prepare('SELECT plan_sha256,unit_count,next_index,mode FROM p07_remote_run WHERE id=1').first();
 if(!q||q.plan_sha256!==r.remote_plan_sha256||q.mode!=='QUARANTINE_ONLY'||q.unit_count!==q.next_index)throw Error('HISTORY_QUARANTINE_MISMATCH');
 const counts=await db.prepare(`SELECT (SELECT COUNT(*) FROM p07_runtime_records) AS records,(SELECT COUNT(*) FROM p07_runtime_links) AS links,(SELECT COUNT(*) FROM p07_remote_records) AS source_records,(SELECT COUNT(*) FROM p07_remote_units) AS units,(SELECT COUNT(*)${joins}) AS joined`).first();
 if(counts.records!==r.record_count||counts.source_records!==r.record_count||counts.joined!==r.record_count||counts.links!==r.link_count||counts.units!==q.unit_count)throw Error('HISTORY_INCOMPLETE');
 const invalid=await db.prepare(`SELECT COUNT(*) AS n${joins} WHERE (s.disposition='tombstone')<>(r.disposition='preserve_tombstone') OR r.original_status_json<>s.original_status_json OR r.source_label<>('legacy:'||s.source_kind) OR u.kind<>'record' OR r.created_at_ms IS NOT json_extract(u.payload_json,'$.timestamp.createdAtMs') OR r.updated_at_ms IS NOT json_extract(u.payload_json,'$.timestamp.updatedAtMs') OR (r.disposition='activation_proposed' AND (s.disposition<>'candidate' OR r.proposed_status IS NOT json_extract(u.payload_json,'$.proposal.status')))`).first();
 if(invalid.n!==0)throw Error('HISTORY_PROVENANCE_MISMATCH');
 const wrongLinks=await db.prepare(`SELECT COUNT(*) AS n FROM p07_runtime_links l LEFT JOIN p07_runtime_records r ON r.id=l.record_id WHERE r.id IS NULL OR r.disposition<>'activation_proposed'`).first();
 if(wrongLinks.n!==0)throw Error('HISTORY_LINK_MISMATCH');
 return true;
}
// Migration-first DEV archive, read-only. Never exposes raw payloads or source Drive IDs.
async function trialReview(db,list,p,search,id,onPhase=()=>{}){
 onPhase('trial_schema');
 const tables=(await db.prepare("SELECT name FROM sqlite_schema WHERE type='table' AND name GLOB 'p07_trial_*' ORDER BY name").all()).results;
 if(!tables.length)return {found:false};
 if(JSON.stringify(tables.map(t=>t.name))!==JSON.stringify(['p07_trial_chunks','p07_trial_files','p07_trial_records','p07_trial_release','p07_trial_sections']))throw Error('TRIAL_SCHEMA_MISMATCH');
 onPhase('trial_release');
 const release=await db.prepare(`SELECT mode,active,tombstones,files,verified,blocked,chunk_count FROM p07_trial_release WHERE id=1`).first();
 const counts=await db.prepare(`SELECT (SELECT COUNT(*) FROM p07_trial_records WHERE deleted=0) AS active,(SELECT COUNT(*) FROM p07_trial_records WHERE deleted=1) AS tombstones,(SELECT COUNT(*) FROM p07_trial_files) AS files,(SELECT COUNT(*) FROM p07_trial_files WHERE verified=1) AS verified,(SELECT COUNT(*) FROM p07_trial_files WHERE verified=0) AS blocked,(SELECT COUNT(*) FROM p07_trial_chunks) AS chunk_count,(SELECT COUNT(*) FROM p07_trial_sections) AS sections`).first();
 if(!release||release.mode!=='DEV_ARCHIVE_ONLY'||counts.sections!==5||['active','tombstones','files','verified','blocked','chunk_count'].some(k=>release[k]!==counts[k]))throw Error('TRIAL_INCOMPLETE');
 onPhase('classification_summary');
 const categories=await classificationSummary(db);
 onPhase('activation_state');
 const activation=await db.prepare('SELECT state,activated_records,historical_records FROM p07_activation_state WHERE id=1').first();
 if(activation?.state==='complete'){
  if(activation.activated_records!==464||activation.historical_records!==10)throw Error('P07_ACTIVATION_COUNTS');
  onPhase('active_projection');
  const activeProjection='id,source_key,source_label,family_key,original_job,original_status_json,status,full_name,phone,email,(SELECT COUNT(*) FROM p07_operational_attachments a WHERE a.application_id=p07_operational_applications.id) AS attachments,(SELECT COUNT(*) FROM p07_drive_plan f WHERE f.record_id=p07_operational_applications.id AND f.state IN (\'pending\',\'reserved\')) AS pending_attachments';
  const activeRow=r=>({id:r.id,source:r.source_label,family:{key:r.family_key,...groups[r.family_key]},original_job:r.original_job,original_status:JSON.parse(r.original_status_json),proposed_status:null,disposition:'active',status:r.status,created_at_ms:null,updated_at_ms:null,full_name:r.full_name,phone:r.phone,email:r.email,pending_attachments:r.pending_attachments,attachments:r.attachments});
  const activeRows=(await db.prepare(`SELECT ${activeProjection} FROM p07_operational_applications ORDER BY id`).all()).results.map(activeRow),activeIds=new Set(activeRows.map(r=>r.id));onPhase('historical_exceptions');
  const historicalRows=(await db.prepare('SELECT id,source_key,original_job,original_state_json,full_name,phone,email,pending_attachments FROM p07_trial_records WHERE deleted=0 ORDER BY id').all()).results.filter(r=>!activeIds.has(r.id)).map(r=>{const status=JSON.parse(r.original_state_json),invalidContact=typeof r.full_name!=='string'||r.full_name.trim().length<1||r.full_name.trim().length>160||typeof r.phone!=='string'||r.phone.length<3||r.phone.length>40||typeof r.email!=='string'||r.email.length>254;return {id:r.id,source:'legacy:'+r.source_key.split(':')[0],family:classifyJobLabel(r.original_job),original_job:r.original_job,original_status:status,proposed_status:null,disposition:'historical_only',status:null,exception_reason:invalidContact?'invalid_required_contact':'unsupported_status',created_at_ms:null,updated_at_ms:null,full_name:r.full_name,phone:r.phone,email:r.email,pending_attachments:r.pending_attachments,attachments:0}});
  onPhase('operational_coverage');
  const allRows=[...activeRows,...historicalRows].sort((a,b)=>a.id.localeCompare(b.id));if(allRows.length!==474||activeRows.length!==464||historicalRows.length!==10)throw Error('P07_OPERATIONAL_COVERAGE');
  if(list){const filtered=allRows.filter(r=>!search||r.full_name.toLowerCase().includes(search.toLowerCase())||r.original_job.toLowerCase().includes(search.toLowerCase())),items=filtered.slice((p-1)*50,p*50+1),pageItems=items.slice(0,50),restored=await restoredIds(db,pageItems);for(const r of pageItems)r.restored_application_id=restored.get(r.id)??null;return {found:true,result:{status:'PASS',ready:true,items:pageItems,page:p,has_more:items.length>50,mode:'P07_OPERATIONAL',categories,activated:464,historical_only:10}};}
  const row=allRows.find(r=>r.id===id);if(row){const restored=await restoredIds(db,[row]);row.restored_application_id=restored.get(row.id)??null;}return {found:true,result:row?{status:'PASS',mode:'P07_OPERATIONAL',record:row}:null};
 }
 const projection=`id,source_key,original_job,original_state_json,full_name,pending_attachments`;
 const toRow=r=>({id:r.id,source:'legacy:'+r.source_key.split(':')[0],family:classifyJobLabel(r.original_job),original_job:r.original_job,original_status:JSON.parse(r.original_state_json),proposed_status:null,disposition:'historical_only',created_at_ms:null,updated_at_ms:null,full_name:r.full_name,pending_attachments:r.pending_attachments});
 if(list){const rows=(await db.prepare(`SELECT ${projection} FROM p07_trial_records WHERE deleted=0 AND (?='' OR instr(lower(full_name),lower(?))>0 OR instr(lower(original_job),lower(?))>0) ORDER BY id LIMIT 51 OFFSET ?`).bind(search,search,search,(p-1)*50).all()).results;return {found:true,result:{status:'PASS',ready:true,items:rows.slice(0,50).map(toRow),page:p,has_more:rows.length>50,mode:'REVIEW_ONLY',categories}};}
 const row=await db.prepare(`SELECT ${projection},phone,email FROM p07_trial_records WHERE deleted=0 AND id=?`).bind(id).first();return {found:true,result:row?{status:'PASS',mode:'REVIEW_ONLY',record:{...toRow(row),phone:row.phone,email:row.email,notes:null,rating:null}}:null};
}
export async function historicalApi(req,env,backend,ctx){
 const u=new URL(req.url),excel=u.pathname==='/api/v1/history/excel',list=u.pathname==='/api/v1/history/records',restore=u.pathname==='/api/v1/history/restore';
 if(req.method!==(restore?'POST':'GET'))return reply({status:'FAIL',error:'METHOD_NOT_ALLOWED'},405);
 const me=()=>backend.fetch(new Request(new URL('/api/v1/me',u.origin),{headers:req.headers}),env,ctx);
 let phase='owner_auth';
 try{
  const auth=await me();if(auth.status!==200)return reply({status:'FAIL',error:auth.status===401?'SIGN_IN_REQUIRED':'HISTORY_UNAVAILABLE'},auth.status===401?401:503);
  const a=await auth.json();if(a.status!=='PASS'||a.role!=='owner')return reply({status:'FAIL',error:'OWNER_REQUIRED'},403);
  if(restore){phase='restore_session';const cookie=req.headers.get('Cookie')??'',token=cookie.match(/(?:^|;\s*)__Host-hrsession=([^;]+)/)?.[1];if(!token)throw Error('RESTORE_SESSION_MISSING');const tokenHash=await hex(await crypto.subtle.digest('SHA-256',new TextEncoder().encode(token))),session=await env.DB.prepare('SELECT user_id FROM hr_sessions WHERE token_hash=? AND revoked_at_ms IS NULL AND expires_at_ms>?').bind(tokenHash,Date.now()).first();if(!session)throw Error('RESTORE_SESSION_INVALID');phase='restore_records';const restored=await restoreP07(req,env.DB,session.user_id),again=await me();if(again.status!==200)return reply({status:'FAIL',error:'SIGN_IN_REQUIRED'},401);const current=await again.json();if(current.status!=='PASS'||current.role!=='owner')return reply({status:'FAIL',error:'OWNER_REQUIRED'},403);return reply({status:'PASS',restored});}
  const allowed=excel?[]:list?['page','q']:['id'];if([...u.searchParams.keys()].some(k=>!allowed.includes(k)||u.searchParams.getAll(k).length!==1))return reply({status:'FAIL',error:'INVALID_QUERY'},400);
  if(excel){phase='excel_review';const db=env.DB,t=await trialExcel(db),again=await me();if(again.status!==200)return reply({status:'FAIL',error:'SIGN_IN_REQUIRED'},401);const current=await again.json();if(current.status!=='PASS'||current.role!=='owner')return reply({status:'FAIL',error:'OWNER_REQUIRED'},403);return reply({status:'PASS',ready:true,mode:'REVIEW_ONLY',count:t.length,items:t});}
  const p=Number(u.searchParams.get('page')??1),search=u.searchParams.get('q')??'',id=u.searchParams.get('id');
  if(excel?u.searchParams.size!==0:list?(!Number.isSafeInteger(p)||p<1||p>10000||search.length>160):!(/^[a-f0-9]{64}$/.test(id??'')))return reply({status:'FAIL',error:'INVALID_QUERY'},400);
  const db=env.DB;let result;phase='readiness';const ready=await readiness(db);
  if(!ready){phase='trial_review';const t=await trialReview(db,list,p,search,id,next=>phase=next);result=t.found?t.result:list?{status:'PASS',ready:false,items:[],page:p,has_more:false,mode:'REVIEW_ONLY'}:null;}
  else if(list){phase='runtime_list';const data=(await db.prepare(`SELECT ${fields}${joins} WHERE ${eligible} AND (?='' OR instr(lower(COALESCE(json_extract(u.payload_json,'$.proposal.full_name'),'')),lower(?))>0) ORDER BY r.created_at_ms DESC,r.id LIMIT 51 OFFSET ?`).bind(search,search,(p-1)*50).all()).results;result={status:'PASS',ready:true,items:data.slice(0,50).map(safeRow),page:p,has_more:data.length>50,mode:'REVIEW_ONLY'};}
  else{phase='runtime_detail';const row=await db.prepare(`SELECT ${fields},json_extract(u.payload_json,'$.proposal.phone') AS phone,json_extract(u.payload_json,'$.proposal.email') AS email,json_extract(u.payload_json,'$.proposal.notes') AS notes,json_extract(u.payload_json,'$.proposal.rating') AS rating${joins} WHERE ${eligible} AND r.id=?`).bind(id).first();if(row)result={status:'PASS',mode:'REVIEW_ONLY',record:{...safeRow(row),phone:row.phone,email:row.email,notes:row.notes,rating:row.rating}};}
  phase='owner_recheck';const again=await me();if(again.status!==200)return reply({status:'FAIL',error:'SIGN_IN_REQUIRED'},401);const current=await again.json();if(current.status!=='PASS'||current.role!=='owner')return reply({status:'FAIL',error:'OWNER_REQUIRED'},403);
  return result?reply(result):reply({status:'FAIL',error:'NOT_FOUND'},404);
 }catch(error){
  const message=typeof error?.message==='string'?error.message:'';
  const code=/^[A-Z0-9_]{1,64}$/.test(message)?message:error?.name==='SyntaxError'?'HISTORY_JSON_INVALID':'HISTORY_UNCLASSIFIED';
  const name=typeof error?.name==='string'&&/^[A-Za-z]{1,32}$/.test(error.name)?error.name:'Unknown';
  const detail=/^[A-Za-z0-9_.:()' -]{1,160}$/.test(message)?message:'REDACTED';
  console.error('HISTORY_READ_FAILURE',JSON.stringify({phase,code,name,detail}));
  return reply({status:'FAIL',error:code},503);
 }
}
