// P07 migration-first: additive DEV archive; no production or hr_* writes.
import {readFileSync,writeFileSync,mkdirSync,existsSync,lstatSync} from 'node:fs';
import {join,resolve} from 'node:path';
import {fileURLToPath} from 'node:url';
import {DatabaseSync} from 'node:sqlite';
import {createHash} from 'node:crypto';
import {findCapture} from './p07_bulk.mjs';
import {attachmentPlan} from './attachment_plan.mjs';
import {digest} from './source_snapshot.mjs';
import {checkConfig} from './target_check.mjs';
const manifest='d88be561a45f40bfa281e6851414b3e676deacad474cf4a9e4861af8c69b8d25';
const backupHash='66be309f05911a4e13119e6f99cef086c97dcd3750b2016c5919e6d152412953';
const read=p=>JSON.parse(readFileSync(p,'utf8').replace(/^\uFEFF/,''));
const sha=b=>createHash('sha256').update(b).digest('hex');
const fail=s=>{throw Error(s)};
const sqlText=s=>"CAST(X'"+Buffer.from(String(s),'utf8').toString('hex')+"' AS TEXT)";
const val=x=>x===null?'NULL':typeof x==='number'&&Number.isSafeInteger(x)?String(x):sqlText(x);
const insert=(table,values)=>`INSERT INTO ${table} VALUES(${values.map(val).join(',')});`;
const txt=x=>String(x??'');
export const ddl=[
 'CREATE TABLE p07_trial_release (id INTEGER PRIMARY KEY CHECK(id=1), manifest_sha256 TEXT NOT NULL, source_sha256 TEXT NOT NULL, plan_sha256 TEXT NOT NULL, active INTEGER NOT NULL, tombstones INTEGER NOT NULL, excel_review INTEGER NOT NULL, files INTEGER NOT NULL, verified INTEGER NOT NULL, blocked INTEGER NOT NULL, chunk_count INTEGER NOT NULL, mode TEXT NOT NULL CHECK(mode=\'DEV_ARCHIVE_ONLY\'))',
 'CREATE TABLE p07_trial_records (id TEXT PRIMARY KEY, source_key TEXT NOT NULL UNIQUE, deleted INTEGER NOT NULL CHECK(deleted IN (0,1)), original_job TEXT NOT NULL, original_state_json TEXT NOT NULL CHECK(json_valid(original_state_json)), full_name TEXT NOT NULL, phone TEXT NOT NULL, email TEXT NOT NULL, source_sha256 TEXT NOT NULL, pending_attachments INTEGER NOT NULL CHECK(pending_attachments>=0))',
 'CREATE TABLE p07_trial_files (file_key TEXT PRIMARY KEY, source_id TEXT NOT NULL UNIQUE, disposition TEXT NOT NULL, verified INTEGER NOT NULL CHECK(verified IN (0,1)), runtime_candidate INTEGER NOT NULL CHECK(runtime_candidate IN (0,1)), bytes INTEGER, sha256 TEXT, metadata_json TEXT NOT NULL CHECK(json_valid(metadata_json)))',
 'CREATE TABLE p07_trial_chunks (section TEXT NOT NULL, ordinal INTEGER NOT NULL, content_b64 TEXT NOT NULL, sha256 TEXT NOT NULL, PRIMARY KEY(section,ordinal))',
 'CREATE TABLE p07_trial_sections (section TEXT PRIMARY KEY, bytes INTEGER NOT NULL, sha256 TEXT NOT NULL, chunk_count INTEGER NOT NULL)',
];
export function makeTrial(prepared,plan,receipts){
 const m=prepared.review.manifest,records=m.records.map(r=>{const p=r.chain?.latest??{},a=r.raw?.answers??[];return [r.id,r.sourceKey,Number(r.deleted),txt(p.dep??p.sourceDepartment??a[1]?.value),JSON.stringify(r.chain?(p.state??null):r.state??'new'),txt(p.en||p.ar||a[2]?.value),txt(p.phone??a[3]?.value),txt(p.email??a[4]?.value),r.sourceSha256,m.attachments.filter(x=>x.recordId===r.id).length];});
 const files=plan.entries.map(e=>{const r=receipts.get(e.key);if(e.disposition==='blocked'){if(r)fail('UNEXPECTED_BLOCKED_RECEIPT');}else if(!r||r.key!==e.key||r.planSha256!==plan.planSha256||r.size!==e.size||!(/^[a-f0-9]{64}$/.test(r.sha256))||typeof r.runtimeCandidate!=='boolean'||(r.runtimeCandidate&&e.disposition!=='runtime_candidate'))fail('RECEIPT_INVALID_OR_MISSING');return [e.key,e.id,e.disposition,Number(!!r),Number(r?.runtimeCandidate??false),e.size,r?.sha256??null,JSON.stringify(e)];});
 const sections={original:prepared.original,review:m,attachment_inventory:prepared.attachmentInventory,attachment_plan:plan,receipts:[...receipts.values()]};
 const chunks=[],sectionRows=[];for(const [name,data] of Object.entries(sections)){const b=Buffer.from(JSON.stringify(data));let n=0;for(let i=0;i<b.length;i+=24000){const part=b.subarray(i,i+24000);chunks.push([name,n++,part.toString('base64'),sha(part)]);}sectionRows.push([name,b.length,sha(b),n]);}
 const counts={active:records.filter(r=>!r[2]).length,tombstones:records.filter(r=>r[2]).length,excelReview:m.items.filter(x=>x.detail.type==='excel_review').length,files:files.length,verified:files.filter(r=>r[3]).length,blocked:files.filter(r=>!r[3]).length,runtimeCandidates:files.filter(r=>r[4]).length,archiveOnly:files.filter(r=>r[3]&&!r[4]).length,chunks:chunks.length};
 const hash=digest([prepared.review.manifestSha256,prepared.sourceSha256,records,files,sectionRows]);
 const release=[1,prepared.review.manifestSha256,prepared.sourceSha256,hash,counts.active,counts.tombstones,counts.excelReview,counts.files,counts.verified,counts.blocked,counts.chunks,'DEV_ARCHIVE_ONLY'];
 const statements=[...ddl.map(x=>x+';'),...records.map(r=>insert('p07_trial_records',r)),...files.map(r=>insert('p07_trial_files',r)),...chunks.map(r=>insert('p07_trial_chunks',r)),...sectionRows.map(r=>insert('p07_trial_sections',r)),insert('p07_trial_release',release)];
 if(statements.some(s=>Buffer.byteLength(s)>95000))fail('D1_STATEMENT_LIMIT');const sql=statements.join('\n')+'\n';
 return {sql,statements,counts,hash,records,files,chunks,sectionRows,release};
}
export function splitTrial(statements, limit=8_000_000){
 stage="batches";const batches=[];let parts=[],size=0;
 for(const statement of statements){const n=Buffer.byteLength(statement)+1;if(n>limit)fail('BATCH_STATEMENT_TOO_LARGE');if(size+n>limit){batches.push(parts.join('\n')+'\n');parts=[];size=0;}parts.push(statement);size+=n;}
 if(parts.length)batches.push(parts.join('\n')+'\n');return batches;
}
export function verifyLocal(db,t){
 for(const [table,rows,order] of [['records',t.records,'id'],['files',t.files,'file_key'],['chunks',t.chunks,'section,ordinal'],['sections',t.sectionRows,'section'],['release',[t.release],'id']]){
 const actual=db.prepare(`SELECT * FROM p07_trial_${table} ORDER BY ${order}`).all().map(r=>Object.values(r));const sort=a=>a.map(r=>JSON.stringify(r)).sort();if(JSON.stringify(sort(actual))!==JSON.stringify(sort(rows)))fail('LOCAL_TRIAL_MISMATCH');}
 for(const [name,len,hash,n] of t.sectionRows){const rs=db.prepare('SELECT * FROM p07_trial_chunks WHERE section=? ORDER BY ordinal').all(name);const buffers=rs.map((r,i)=>{const b=Buffer.from(r.content_b64,'base64');if(r.ordinal!==i||sha(b)!==r.sha256)fail('CHUNK_MISMATCH');return b});const b=Buffer.concat(buffers);if(rs.length!==n||b.length!==len||sha(b)!==hash)fail('SECTION_MISMATCH');JSON.parse(b.toString('utf8'));}
 if(db.prepare('PRAGMA quick_check').get().quick_check!=='ok'||db.prepare('PRAGMA foreign_key_check').all().length)fail('LOCAL_DB_INTEGRITY');
}
const publicQuery=`SELECT r.plan_sha256,r.mode,r.active,r.tombstones,r.excel_review,r.files,r.verified,r.blocked,r.chunk_count,(SELECT COUNT(*) FROM p07_trial_records WHERE deleted=0) AS actual_active,(SELECT COUNT(*) FROM p07_trial_records WHERE deleted=1) AS actual_tombstones,(SELECT COUNT(*) FROM p07_trial_files) AS actual_files,(SELECT COUNT(*) FROM p07_trial_files WHERE verified=1) AS actual_verified,(SELECT COUNT(*) FROM p07_trial_files WHERE verified=0) AS actual_blocked,(SELECT COUNT(*) FROM p07_trial_chunks) AS actual_chunks,(SELECT COUNT(*) FROM p07_trial_sections) AS actual_sections FROM p07_trial_release r WHERE id=1;`;
export {publicQuery};
let stage="startup";
function main(){const root=resolve(process.argv[3]??''),project=fileURLToPath(new URL('..',import.meta.url));stage="config";checkConfig(read(join(project,'wrangler.dev.json')));const mode=process.argv[2];if(!['prepare','verify'].includes(mode))fail('USAGE');const out=join(root,'Trial_'+manifest.slice(0,16));
 if(mode==='verify'){const s=read(join(out,'summary.json')),raw=read(process.argv[4]);if(!Array.isArray(raw)||raw.length!==1||raw[0].success!==true||raw[0].results?.length!==1)fail('REMOTE_RESULT_INVALID');const r=raw[0].results[0];if(r.plan_sha256!==s.planSha256||r.mode!=='DEV_ARCHIVE_ONLY'||r.active!==s.active||r.actual_active!==s.active||r.tombstones!==s.tombstones||r.actual_tombstones!==s.tombstones||r.excel_review!==s.excelReview||r.files!==s.files||r.actual_files!==s.files||r.verified!==s.verified||r.actual_verified!==s.verified||r.blocked!==s.blocked||r.actual_blocked!==s.blocked||r.chunk_count!==s.chunks||r.actual_chunks!==s.chunks||r.actual_sections!==5)fail('REMOTE_TRIAL_COUNTS_MISMATCH');console.log(JSON.stringify({...s,remoteArchive:'COUNTS_MATCH',operationalActivation:'NOT_DONE',driveUpload:'NOT_DONE',p07:'PARTIAL'},null,2));return;}
 stage="backup";const backup=readFileSync(join(root,'D1_Backup.sql'));if(sha(backup)!==backupHash)fail('BACKUP_HASH_CHANGED');stage="capture";const {first,second,prepared}=findCapture(root);stage="attachments";const plan=attachmentPlan(first,second),bulk=join(root,'Bulk_'+manifest.slice(0,16),'PRIVATE_attachment_copies');if(digest(read(join(bulk,'plan.json')))!==digest(plan))fail('ATTACHMENT_PLAN_CHANGED');const receipts=new Map();for(const e of plan.entries.filter(e=>e.disposition!=='blocked')){const r=read(join(bulk,'receipts',e.key+'.json'));for(const d of ['primary','backup']){const p=join(bulk,d,e.key+'.bin'),st=lstatSync(p);if(!st.isFile()||st.isSymbolicLink()||st.size!==e.size)fail('LOCAL_COPY_MISSING_OR_WRONG_SIZE');}receipts.set(e.key,r);}
 stage="generate";const t=makeTrial(prepared,plan,receipts);if(t.counts.active!==474||t.counts.tombstones!==1||t.counts.excelReview!==41||t.counts.files!==414||t.counts.verified!==405||t.counts.blocked!==9||t.counts.runtimeCandidates!==347)fail('EXPECTED_COUNTS_CHANGED');
 stage="batches";const batches=splitTrial(t.statements);const batchManifest=batches.map((b,i)=>({name:'PRIVATE_batch_'+String(i+1).padStart(5,'0')+'.sql',bytes:Buffer.byteLength(b),sha256:sha(b)}));
 const summary={...t.counts,batches:batchManifest.length,planSha256:t.hash,sqlSha256:sha(t.sql),mode:'DEV_ARCHIVE_ONLY',localTrial:'PASS',remoteArchive:'NOT_RUN',operationalActivation:'NOT_DONE',driveUpload:'NOT_DONE',p07:'PARTIAL'};
 stage="output_directory";if(!existsSync(out))mkdirSync(out,{mode:0o700});else if(lstatSync(out).isSymbolicLink()||!lstatSync(out).isDirectory())fail('UNSAFE_OUTPUT');
 stage='restore_backup';const db=new DatabaseSync(':memory:');try{db.exec('PRAGMA foreign_keys=OFF');
 try { db.exec(backup.toString('utf8').replace(/^\uFEFF/,'')); } catch(e) {
 const msg=String(e.message??''); const categories=[[/foreign key/i,'FOREIGN_KEY'],[/no such table/i,'MISSING_TABLE'],[/already exists/i,'DUPLICATE_OBJECT'],[/no such (function|module|collation)/i,'UNSUPPORTED_SQL_FEATURE'],[/syntax error|unrecognized token/i,'SQL_SYNTAX'],[/constraint/i,'CONSTRAINT'],[/transaction/i,'TRANSACTION']];
 console.error('RESTORE_ERROR_CATEGORY: '+(categories.find(([r])=>r.test(msg))?.[1]??'OTHER')); throw e;
 }
 stage='restore_integrity';if(db.isTransaction)fail('BACKUP_TRANSACTION_OPEN');db.exec('PRAGMA foreign_keys=ON');if(db.prepare('PRAGMA foreign_keys').get().foreign_keys!==1)fail('FOREIGN_KEYS_NOT_ENABLED');if(db.prepare('PRAGMA quick_check').get().quick_check!=='ok'||db.prepare('PRAGMA foreign_key_check').all().length)fail('BACKUP_INTEGRITY_FAILED');stage='baseline';const before=db.prepare("SELECT name FROM sqlite_schema WHERE type='table' AND (name GLOB 'hr_*' OR name GLOB 'p01_*') ORDER BY name").all().map(r=>[r.name,digest(db.prepare(`SELECT * FROM [${r.name}]`).all())]);if(before.length!==25)fail('BASELINE_TABLE_COUNT');stage='local_insert';db.exec('BEGIN');try{for(const batch of batches)db.exec(batch);stage='local_verify';verifyLocal(db,t);db.exec('COMMIT');}catch(e){db.exec('ROLLBACK');throw e;}for(const [name,h] of before)if(digest(db.prepare(`SELECT * FROM [${name}]`).all())!==h)fail('BASELINE_CHANGED');}finally{db.close();}
 stage="write_output";for(const [name,data] of [['PRIVATE_trial.sql',t.sql],['summary.json',JSON.stringify(summary,null,2)],['verify.sql',publicQuery],['batches.json',JSON.stringify(batchManifest,null,2)],...batches.map((b,i)=>[batchManifest[i].name,b])]){const p=join(out,name);if(existsSync(p)){if(lstatSync(p).isSymbolicLink()||readFileSync(p,'utf8')!==data)fail('EXISTING_TRIAL_CHANGED');}else writeFileSync(p,data,{flag:'wx',mode:0o600});}
 console.log(JSON.stringify(summary,null,2));}
if(process.argv[1]&&resolve(process.argv[1])===fileURLToPath(import.meta.url)){try{main()}catch(e){console.error('TRIAL_STOP: '+(/^[A-Z0-9_]{1,80}$/.test(e.message)?e.message:'PRIVATE_INPUT_OR_SQL_ERROR'));console.error("TRIAL_STAGE: "+stage);console.error("ERROR_TYPE: "+(e instanceof TypeError?"TypeError":e instanceof RangeError?"RangeError":"Error"));if(typeof e.code==="string"&&/^(ERR_[A-Z0-9_]+|ENOENT|EACCES|EPERM|EEXIST|ENOSPC|SQLITE_[A-Z0-9_]+)$/.test(e.code))console.error("ERROR_CODE: "+e.code);const loc=String(e.stack??"").split("\n").slice(1).map(x=>x.match(/([a-zA-Z0-9_-]+\.mjs):(\d+):(\d+)\)?$/)).find(Boolean);if(loc)console.error("ERROR_LOCATION: "+loc[1]+":"+loc[2]+":"+loc[3]);process.exitCode=2;}}
