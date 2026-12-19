// P07 local recovery: immutable, resumable copies on a second Windows volume.
import {createHash,randomUUID} from 'node:crypto';
import {createReadStream,constants,existsSync,readFileSync} from 'node:fs';
import {copyFile,link,mkdir,readFile,stat,unlink,writeFile} from 'node:fs/promises';
import {join,parse,resolve} from 'node:path';
import {DatabaseSync} from 'node:sqlite';
import {fileURLToPath} from 'node:url';

const fail=code=>{throw Error(code)};
const hex=/^[0-9a-f]{64}$/;
const sha=async path=>{const h=createHash('sha256');for await(const b of createReadStream(path))h.update(b);return h.digest('hex')};
const json=path=>JSON.parse(readFileSync(path,'utf8').replace(/^\uFEFF/,''));
async function checked(path,size,hash){const s=await stat(path);if(!s.isFile()||s.size!==size||await sha(path)!==hash)fail('LOCAL_HASH_OR_SIZE_MISMATCH')}
async function saveOnce(path,bytes){if(existsSync(path)){if(!readFileSync(path).equals(bytes))fail('EXISTING_MANIFEST_CHANGED');return}const tmp=path+'.'+randomUUID()+'.tmp';await writeFile(tmp,bytes,{flag:'wx'});try{await link(tmp,path)}finally{await unlink(tmp)}}
async function copyOnce(source,target,size,hash){if(existsSync(target)){await checked(target,size,hash);return 'reused'}const tmp=target+'.'+randomUUID()+'.tmp';try{await copyFile(source,tmp,constants.COPYFILE_EXCL);await checked(tmp,size,hash);await link(tmp,target);return 'copied'}finally{if(existsSync(tmp))await unlink(tmp)}}
function restore(sql){const db=new DatabaseSync(':memory:');try{db.exec('PRAGMA foreign_keys=OFF');db.exec(readFileSync(sql,'utf8').replace(/^\uFEFF/,''));if(db.isTransaction)fail('RESTORE_OPEN_TRANSACTION');db.exec('PRAGMA foreign_keys=ON');if(db.prepare('PRAGMA integrity_check').get().integrity_check!=='ok'||db.prepare('PRAGMA foreign_key_check').all().length)fail('RESTORE_INTEGRITY_FAILED');const r=db.prepare('SELECT * FROM p07_trial_release WHERE id=1').get();if(!r||r.active!==474||r.tombstones!==1||r.excel_review!==41||r.files!==414||r.verified!==405||r.blocked!==9||r.chunk_count!==955||r.mode!=='DEV_ARCHIVE_ONLY')fail('ARCHIVE_COUNTS_CHANGED');const counts=db.prepare('SELECT (SELECT count(*) FROM p07_trial_records WHERE deleted=0) active,(SELECT count(*) FROM p07_trial_records WHERE deleted=1) tombstones,(SELECT count(*) FROM p07_trial_files WHERE verified=1) verified,(SELECT count(*) FROM p07_trial_files WHERE verified=0) blocked').get();if(counts.active!==474||counts.tombstones!==1||counts.verified!==405||counts.blocked!==9)fail('ARCHIVE_ROWS_CHANGED');return {integrity:'PASS',archive:counts}}finally{db.close()}}
export async function verifyLocalRecovery({exportSql,sourceRoot,mirrorRoot,copy=true}){
 const sql=resolve(exportSql),source=resolve(sourceRoot),mirror=resolve(mirrorRoot);if(parse(source).root.toLowerCase()===parse(mirror).root.toLowerCase())fail('BACKUP_NOT_INDEPENDENT_VOLUME');
 const plan=json(join(source,'Bulk_d88be561a45f40bf','PRIVATE_attachment_copies','plan.json'));
 if(plan.entries?.length!==414||plan.entries.filter(e=>e.disposition==='blocked').length!==9)fail('ATTACHMENT_PLAN_CHANGED');
 const copies=join(source,'Bulk_d88be561a45f40bf','PRIVATE_attachment_copies');
 const snapshot=restore(sql),sqlSize=(await stat(sql)).size,sqlHash=await sha(sql);
 if(copy)await mkdir(join(mirror,'files'),{recursive:true});
 const files=[];let copied=0,reused=0,bytes=0;
 for(const e of plan.entries){if(e.disposition==='blocked')continue;
  const receipt=json(join(copies,'receipts',e.key+'.json'));
  if(receipt.key!==e.key||receipt.planSha256!==plan.planSha256||receipt.size!==e.size||!hex.test(receipt.sha256))fail('RECEIPT_CHANGED');
  for(const role of ['primary','backup'])await checked(join(copies,role,e.key+'.bin'),e.size,receipt.sha256);
  const target=join(mirror,'files',e.key+'.bin');if(copy){const result=await copyOnce(join(copies,'primary',e.key+'.bin'),target,e.size,receipt.sha256);if(result==='copied')copied++;else reused++;}else await checked(target,e.size,receipt.sha256);
  files.push({key:e.key,size:e.size,sha256:receipt.sha256,disposition:e.disposition});bytes+=e.size;
 }
 const mirrorSql=join(mirror,'DEV_Before_Operational.sql');if(copy){const result=await copyOnce(sql,mirrorSql,sqlSize,sqlHash);if(result==='copied')copied++;else reused++;}else await checked(mirrorSql,sqlSize,sqlHash);
 const body={version:1,sourcePlanSha256:plan.planSha256,sql:{size:sqlSize,sha256:sqlHash},files,archive:snapshot.archive};
 const manifest=join(mirror,'manifest.json');if(copy)await saveOnce(manifest,Buffer.from(JSON.stringify(body)+'\n'));else if(JSON.stringify(json(manifest))!==JSON.stringify(body))fail('RECOVERY_MANIFEST_CHANGED');
 return {status:'LOCAL_BACKUP_PASS',volume:parse(mirror).root,files:files.length,blocked:9,bytes,copied,reused,sqlSha256:sqlHash,restore:snapshot.integrity};
}
if(process.argv[1]&&resolve(process.argv[1])===fileURLToPath(import.meta.url)){
 const [mode,sql,source,mirror]=process.argv.slice(2);try{if(!['snapshot','verify'].includes(mode)||!sql||!source||!mirror)fail('USAGE');console.log(JSON.stringify(await verifyLocalRecovery({exportSql:sql,sourceRoot:source,mirrorRoot:mirror,copy:mode==='snapshot'})))}catch(e){console.error('LOCAL_RECOVERY_STOP: '+(/^[A-Z0-9_]+$/.test(e.message)?e.message:'PRIVATE_IO_ERROR'));process.exitCode=2;}
}
