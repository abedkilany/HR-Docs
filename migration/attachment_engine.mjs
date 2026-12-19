// Local two-copy rehearsal, never a live import. Only a trusted single operator may access this directory.
import {createHash,randomUUID} from 'node:crypto';
import {createReadStream,createWriteStream} from 'node:fs';
import {mkdir,lstat,readFile,open,link,unlink,readdir} from 'node:fs/promises';
import {join,resolve} from 'node:path';
import {Transform} from 'node:stream';
import {pipeline} from 'node:stream/promises';
import {digest} from './source_snapshot.mjs';
import {MAX_ARCHIVE_BYTES} from './attachment_plan.mjs';
const fail=x=>{throw Error(x)};
async function stat(path){try{return await lstat(path)}catch(e){if(e.code==='ENOENT')return null;throw e;}}
async function regular(path){const s=await stat(path);if(s&&(!s.isFile()||s.isSymbolicLink()))fail('UNSAFE_FILE_PATH');return s;}
async function directory(path){const s=await stat(path);if(!s?.isDirectory()||s.isSymbolicLink())fail('UNSAFE_DIRECTORY');}
async function separate(a,b){const x=await regular(a),y=await regular(b);if(!x||!y||x.dev===y.dev&&x.ino===y.ino)fail('COPIES_NOT_DISTINCT');}
async function sync(path){const h=await open(path,'r+');try{await h.sync()}finally{await h.close()}}
async function atomicJson(path,value){const tmp=path+'.'+randomUUID()+'.tmp';const h=await open(tmp,'wx',0o600);try{await h.writeFile(JSON.stringify(value));await h.sync()}finally{await h.close()}try{await link(tmp,path)}finally{await unlink(tmp)}}
function meter(limit){let size=0,head=Buffer.alloc(0);const sha=createHash('sha256'),md5=createHash('md5');return {stream:new Transform({transform(chunk,enc,cb){size+=chunk.length;if(size>limit)return cb(Error('SIZE_LIMIT_EXCEEDED'));sha.update(chunk);md5.update(chunk);if(head.length<16)head=Buffer.concat([head,chunk.subarray(0,16-head.length)]);cb(null,chunk)}}),result:()=>({size,sha256:sha.digest('hex'),md5:md5.digest('hex'),head:head.toString('hex')})};}
async function hashFile(path,limit){await regular(path);const m=meter(limit);const sink=new Transform({transform(_c,_e,cb){cb()}});await pipeline(createReadStream(path),m.stream,sink);return m.result();}
function checkHash(e,h){if(h.size!==e.size||h.md5!==e.metadata.md5.toLowerCase())fail('SOURCE_CHECKSUM_OR_SIZE_MISMATCH');}
function signature(mime,hex){return mime==='application/pdf'?hex.startsWith('255044462d'):mime==='image/png'?hex.startsWith('89504e470d0a1a0a'):mime==='image/jpeg'?hex.startsWith('ffd8ff'):false;}
function checkMeta(e,m){if(!m||m.id!==e.id||String(m.size)!==String(e.size)||m.version!==e.metadata.version||m.mime_type!==e.metadata.mime_type||m.md5?.toLowerCase()!==e.metadata.md5.toLowerCase()||m.can_download!==true||m.trashed===true)fail('SOURCE_METADATA_DRIFT');}
async function copyAtomic(path,source,e,expected){const tmp=path+'.'+randomUUID()+'.tmp';const m=meter(e.size);try{await pipeline(source,m.stream,createWriteStream(tmp,{flags:'wx',mode:0o600}));const h=m.result();checkHash(e,h);if(expected&&h.sha256!==expected)fail('COPY_SHA256_MISMATCH');await sync(tmp);await link(tmp,path);return h;}finally{if(await regular(tmp))await unlink(tmp);}}
function verifyPlan(plan){const {planSha256,...body}=plan??{};if(body.version!==1||body.mode!=='LOCAL_ATTACHMENT_REHEARSAL_ONLY'||body.liveGate!=='BLOCKED_NO_IMPORT'||digest(body)!==planSha256||!Array.isArray(body.entries))fail('INVALID_ATTACHMENT_PLAN');const keys=new Set();for(const e of body.entries){if(!/^[A-Za-z0-9_-]{1,256}$/.test(e.id)||e.key!==digest(['p07-file-v1',e.id])||keys.has(e.key)||!['blocked','archive_only','runtime_candidate'].includes(e.disposition))fail('INVALID_ATTACHMENT_ENTRY');keys.add(e.key);if(e.disposition!=='blocked'&&(!Number.isSafeInteger(e.size)||e.size<0||e.size>MAX_ARCHIVE_BYTES||!/^[a-f0-9]{32}$/i.test(e.metadata?.md5??'')||!/^\d+$/.test(e.metadata.version??'')))fail('INVALID_COPY_METADATA');}}
// Adapter exposes metadata(id) and read(id), both read-only. No URL supplied by source cells is fetched.
export async function rehearseAttachments(plan,{output,adapter,resume=false,afterPrimary=async()=>{},concurrency=1,progress=()=>{},continueOnError=false}){
 verifyPlan(plan);if(!Number.isInteger(concurrency)||concurrency<1||concurrency>4)fail('INVALID_CONCURRENCY');const root=resolve(output),primary=join(root,'primary'),backup=join(root,'backup'),receipts=join(root,'receipts'),manifest=join(root,'plan.json'),lock=join(root,'RUN.lock');
 if(!resume){await mkdir(root,{mode:0o700});await mkdir(primary,{mode:0o700});await mkdir(backup,{mode:0o700});await mkdir(receipts,{mode:0o700});await atomicJson(manifest,plan);}else{for(const d of [root,primary,backup,receipts])await directory(d);await regular(manifest);if(digest(JSON.parse(await readFile(manifest,'utf8')))!==digest(plan))fail('PLAN_CHANGED');}
 const lh=await open(lock,'wx',0o600);try{
 const allowed=new Set(plan.entries.filter(e=>e.disposition!=='blocked').map(e=>e.key));
 for(const [d,suffix] of [[primary,'.bin'],[backup,'.bin'],[receipts,'.json']])for(const name of await readdir(d)){if(!name.endsWith(suffix)||!allowed.has(name.slice(0,-suffix.length)))fail('UNEXPECTED_FILE_REVIEW');}
 let verified=0,runtimeCandidates=0,archiveOnly=0,bytes=0,reused=0;
 const entries=plan.entries.filter(e=>e.disposition!=='blocked');let cursor=0,finished=0,stop=false;const failures=[];
 async function one(e){const a=join(primary,e.key+'.bin'),b=join(backup,e.key+'.bin'),r=join(receipts,e.key+'.json');
  // Re-download after an uncommitted interruption to establish fresh SHA-256, not just MD5.
  const prior=await regular(r);let h;
  if(prior){checkMeta(e,await adapter.metadata(e.id));await separate(a,b);const old=JSON.parse(await readFile(r,'utf8'));if(old.planSha256!==plan.planSha256||old.key!==e.key||old.size!==e.size||!await regular(a)||!await regular(b))fail('RECEIPT_MISMATCH');h=await hashFile(a,e.size);const bh=await hashFile(b,e.size);checkHash(e,h);checkHash(e,bh);if(h.sha256!==old.sha256||bh.sha256!==h.sha256||old.runtimeCandidate!==(e.disposition==='runtime_candidate'&&signature(e.metadata.mime_type,h.head)))fail('COMMITTED_COPY_MISMATCH');reused++;
  }else{
   checkMeta(e,await adapter.metadata(e.id));
   if(await regular(a)){h=await hashFile(a,e.size);checkHash(e,h);const m=meter(e.size),sink=new Transform({transform(_c,_e,cb){cb()}});await pipeline(await adapter.read(e.id),m.stream,sink);const fresh=m.result();checkHash(e,fresh);if(fresh.sha256!==h.sha256)fail('UNCOMMITTED_COPY_MISMATCH');}
   else h=await copyAtomic(a,await adapter.read(e.id),e);
   checkMeta(e,await adapter.metadata(e.id));await afterPrimary(e);
   if(await regular(b)){const bh=await hashFile(b,e.size);checkHash(e,bh);if(bh.sha256!==h.sha256)fail('BACKUP_SHA256_MISMATCH');}
   else await copyAtomic(b,createReadStream(a),e,h.sha256);
   await separate(a,b);const ah=await hashFile(a,e.size),bh=await hashFile(b,e.size);checkHash(e,ah);checkHash(e,bh);if(ah.sha256!==h.sha256||bh.sha256!==h.sha256)fail('COPY_SHA256_MISMATCH');
   checkMeta(e,await adapter.metadata(e.id));await atomicJson(r,{version:1,planSha256:plan.planSha256,key:e.key,size:e.size,sha256:h.sha256,runtimeCandidate:e.disposition==='runtime_candidate'&&signature(e.metadata.mime_type,h.head)});
  }
  verified++;bytes+=e.size;if(e.disposition==='runtime_candidate'&&signature(e.metadata.mime_type,h.head))runtimeCandidates++;else archiveOnly++;
 }
 async function worker(){while(!stop&&cursor<entries.length){const e=entries[cursor++];try{await one(e);}catch(err){failures.push({key:e.key,code:/^[A-Z][A-Z0-9_]{1,80}$/.test(err.message)?err.message:'LOCAL_IO_OR_READ_FAILED'});if(!continueOnError||/GOOGLE_READ_FAILED_(401|403|429)|ENOSPC/.test(err.message+' '+err.code))stop=true;}finally{finished++;progress({finished,total:entries.length,verified,failed:failures.length});}}}
 await Promise.all(Array.from({length:concurrency},worker));if(failures.length&&!continueOnError)fail(failures[0].code);
 return {mode:plan.mode,liveGate:plan.liveGate,verified,archiveOnly,runtimeCandidates,blocked:plan.summary.blocked,unparsed:plan.summary.unparsed,bytesPerCopy:bytes,reused,failed:failures.length,notAttempted:entries.length-finished,failures,independentStorageVerified:false};
 }finally{await lh.close();await unlink(lock);}
}
