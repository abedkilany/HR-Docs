import {test} from 'node:test';
import assert from 'node:assert/strict';
import worker from './cloudflare/worker.mjs';
import {mutationApi} from './cloudflare/mutations.mjs';
import {nativeTransport} from './cloudflare/native.mjs';
const origin='https://ali-baba-hr-v050-dev.alibabasupermarket13.workers.dev';
const aid='aaaaaaaa-aaaa-4aaa-aaaa-aaaaaaaaaaaa',fid='bbbbbbbb-bbbb-4bbb-bbbb-bbbbbbbbbbbb',key='cccccccc-cccc-4ccc-cccc-cccccccccccc';
const make=(path,body,headers={Origin:origin})=>new Request(origin+path,{method:'POST',headers,body});
const form=()=>new URLSearchParams({job_id:aid,full_name:'Synthetic',phone:'1234',email:'',request_key:key});
const upload=()=>{const f=new FormData();f.set('request_key',key);f.set('file',new Blob(['%PDF-test'],{type:'application/pdf'}),'test.pdf');return f;};
const mock=fn=>({fetch:fn});
test('actual backend rejects anonymous creation, upload, and removal',async()=>{
 for(const [p,b] of [['/api/v1/application/create',form()],['/api/v1/attachment/upload?id='+aid,upload()],['/api/v1/attachment/remove?id='+aid,new URLSearchParams({file:fid,confirm:'yes'})]])assert.equal((await worker.fetch(make(p,b),{})).status,401,p);
});
test('mutation endpoints reject GET and wrong origin before dispatch',async()=>{
 for(const p of ['/api/v1/application/create','/api/v1/attachment/upload?id='+aid,'/api/v1/attachment/remove?id='+aid]){
  assert.equal((await worker.fetch(new Request(origin+p),{})).status,405);
  assert.equal((await worker.fetch(make(p,form(),{Origin:'https://evil.invalid'}),{})).status,403);
 }
});
test('manual creation forces application kind and keeps stable key; unexpected fields denied',async()=>{
 let called=0;const backend=mock(async r=>{called++;assert.equal(new URL(r.url).pathname,'/staff/recruitment/create');const f=await r.formData();assert.equal(f.get('kind'),'application');assert.equal(f.get('request_key'),key);return new Response(null,{status:303,headers:{Location:'/staff/recruitment'}});});
 for(let i=0;i<2;i++)assert.equal((await mutationApi(make('/api/v1/application/create',form()),{},backend)).status,200);
 const f=form();f.set('kind','department');assert.equal((await mutationApi(make('/api/v1/application/create',f),{},backend)).status,400);assert.equal(called,2);
});
test('manual create bounded request and duplicate keys rejected',async()=>{
 const backend=mock(()=>{throw Error('should not reach');});const f=form();f.set('full_name','x'.repeat(2200));assert.equal((await mutationApi(make('/api/v1/application/create',f),{},backend)).status,413);
 const d=form();d.append('job_id',fid);assert.equal((await mutationApi(make('/api/v1/application/create',d),{},backend)).status,400);
});
test('upload and replacement forward intact multipart and exact application scope',async()=>{
 for(const replace of [false,true]){const backend=mock(async r=>{const u=new URL(r.url);assert.equal(u.pathname,'/staff/attachments/upload');assert.equal(u.searchParams.get('id'),aid);assert.equal(u.searchParams.get('replace'),replace?fid:null);const f=await r.formData();assert.equal(f.get('request_key'),key);assert.equal(f.get('file').name,'test.pdf');assert.equal(await f.get('file').text(),'%PDF-test');return new Response(null,{status:303,headers:{Location:'/staff/attachments?id='+aid}});});const r=await mutationApi(make('/api/v1/attachment/upload?id='+aid+(replace?'&replace='+fid:''),upload()),{},backend);assert.equal(r.status,200);assert.equal((await r.json()).status,'PASS');}
});
test('removal retains explicit confirmation and never calls Drive directly',async()=>{
 const backend=mock(async r=>{assert.equal(new URL(r.url).pathname,'/staff/attachments/remove');const f=await r.formData();assert.equal(f.get('file'),fid);assert.equal(f.get('confirm'),'yes');return new Response(null,{status:303,headers:{Location:'/staff/attachments?id='+aid}});});assert.equal((await mutationApi(make('/api/v1/attachment/remove?id='+aid,new URLSearchParams({file:fid,confirm:'yes'})),{},backend)).status,200);
});
test('wrong redirect, HTML success, conflict and server failures never become PASS',async()=>{
 for(const [status,loc,expected] of [[303,'/staff',502],[200,null,502],[409,null,409],[413,null,413],[503,null,503]]){
 const r=await mutationApi(make('/api/v1/attachment/upload?id='+aid,upload()),{},mock(()=>new Response(null,{status,headers:loc?{Location:loc}:{}})));assert.equal(r.status,expected);assert.equal((await r.json()).status,'FAIL');}
});
test('invalid scope and query ambiguity are denied',async()=>{
 for(const p of ['/api/v1/attachment/upload?id=bad','/api/v1/attachment/upload?id='+aid+'&id='+fid,'/api/v1/attachment/upload?id='+aid+'&replace=bad','/api/v1/attachment/remove?id='+aid+'&replace='+fid,'/api/v1/attachment/upload?id='+aid+'&drive_id=secret'])assert.equal((await mutationApi(make(p,upload()),{},mock(()=>{throw Error('must not call');}))).status,400);
});
test('native transport allows only the exact new POST routes, still blocks direct staff writes',()=>{
 const headers={Authorization:'Bearer '+'x'.repeat(43)};
 for(const p of ['/api/v1/application/create','/api/v1/attachment/upload?id='+aid,'/api/v1/attachment/remove?id='+aid]){const r=nativeTransport(make(p,form(),headers));assert.equal(r.headers.get('Origin'),origin);assert.equal(r.headers.get('Authorization'),null);assert.match(r.headers.get('Cookie'),/__Host-hrsession=/);}
 assert.equal(nativeTransport(make('/staff/attachments/remove?id='+aid,form(),headers)),null);
});
