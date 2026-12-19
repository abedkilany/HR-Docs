import test from 'node:test';
import assert from 'node:assert/strict';
import {mkdtemp,mkdir,writeFile,readFile,rm} from 'node:fs/promises';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {createHash} from 'node:crypto';
import {uploadLocalDrive,googleUploadDriver} from './p07_drive_local.mjs';
const sha=b=>createHash('sha256').update(b).digest('hex'),md5=b=>createHash('md5').update(b).digest('hex');
test('single account upload resumes without duplicates and detects changed remote bytes',async t=>{
 const root=await mkdtemp(join(tmpdir(),'p07-drive-'));t.after(()=>rm(root,{recursive:true,force:true}));const source=join(root,'source'),mirror=join(root,'mirror'),out=join(root,'journal');
 const copy=join(source,'Bulk_d88be561a45f40bf','PRIVATE_attachment_copies');await mkdir(copy,{recursive:true});await mkdir(join(mirror,'files'),{recursive:true});
 const data=Buffer.from('%PDF-synthetic');const entries=[];for(let i=0;i<414;i++){const disposition=i<347?'runtime_candidate':i<405?'archive_only':'blocked';entries.push({id:'source'+i,key:sha('file'+i),size:data.length,metadata:{mime_type:'application/pdf',md5:md5(data)},disposition})}
 const plan={planSha256:sha('plan'),entries};await writeFile(join(copy,'plan.json'),JSON.stringify(plan));await writeFile(join(mirror,'manifest.json'),JSON.stringify({sourcePlanSha256:plan.planSha256,files:entries.filter(x=>x.disposition!=='blocked').map(x=>({key:x.key,size:x.size,sha256:sha(data),disposition:x.disposition}))}));await writeFile(join(mirror,'files',entries[0].key+'.bin'),data);
 const account='account',folder='folder',objects=new Map();let writes=0;const permissions=[{id:account,type:'user',role:'owner'}],owners=[{permissionId:account}],folderMeta={id:folder,mimeType:'application/vnd.google-apps.folder',trashed:false,capabilities:{canAddChildren:true},permissions,owners};
 const driver={account:async()=>account,metadata:async id=>id===folder?folderMeta:objects.get(id)?.meta??null,freeBytes:async()=>1e9,reserve:async()=> 'reserved'+(writes+1),list:async()=>[...objects.keys()],upload:async x=>{writes++;const bytes=await readFile(x.path);objects.set(x.id,{bytes,meta:{id:x.id,trashed:false,parents:[folder],owners,permissions,appProperties:{hrP07File:x.key},name:x.name,mimeType:x.mimeType,size:x.size,md5Checksum:md5(bytes)}})},read:async id=>[objects.get(id).bytes]};
 await assert.rejects(uploadLocalDrive({sourceRoot:source,mirrorRoot:mirror,output:out,folder,expectedAccount:'other',driver,maxFiles:1}),/DRIVE_ACCOUNT_MISMATCH/);assert.equal(writes,0);
 const first=await uploadLocalDrive({sourceRoot:source,mirrorRoot:mirror,output:out,folder,expectedAccount:account,driver,maxFiles:1});assert.equal(first.status,'UPLOAD_PARTIAL');assert.equal(first.verified,1);assert.equal(writes,1);
 const again=await uploadLocalDrive({sourceRoot:source,mirrorRoot:mirror,output:out,folder,expectedAccount:account,driver,resume:true,maxFiles:0});assert.equal(again.reused,1);assert.equal(writes,1);
 const obj=objects.values().next().value;obj.bytes=Buffer.from('%PDF-corrupted');await assert.rejects(uploadLocalDrive({sourceRoot:source,mirrorRoot:mirror,output:out,folder,expectedAccount:account,driver,resume:true,maxFiles:0}),/UPLOADED_BYTES_MISMATCH/);
});
test('Google resumable request uses a pinned session and exact file bytes',async t=>{
 const root=await mkdtemp(join(tmpdir(),'p07-wire-'));t.after(()=>rm(root,{recursive:true,force:true}));const path=join(root,'test.bin'),bytes=Buffer.from('%PDF-test');await writeFile(path,bytes);
 const calls=[],fetchImpl=async (url,init)=>{const u=new URL(url);calls.push({method:init.method,url:u.href,headers:init.headers});
  if(init.method==='POST')return new Response('{}',{status:200,headers:{Location:'https://www.googleapis.com/upload/drive/v3/files?upload_id=synthetic'}});
  if(init.method==='PUT'){assert.deepEqual(Buffer.from(await new Response(init.body).arrayBuffer()),bytes);return new Response('{}',{status:200})}
  throw Error('unexpected');
 };
 await googleUploadDriver('private-synthetic-token',{fetchImpl}).upload({id:'reserved',folder:'folder',name:'file.bin',mimeType:'application/pdf',key:'hash',path,size:bytes.length});
 assert.equal(calls.length,2);assert.equal(calls[0].method,'POST');assert.equal(calls[1].method,'PUT');assert.equal(calls[1].headers['Content-Range'],`bytes 0-${bytes.length-1}/${bytes.length}`);
 assert.ok(calls.every(c=>c.url.startsWith('https://www.googleapis.com/')));
});
