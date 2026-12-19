import {test} from 'node:test';
import assert from 'node:assert/strict';
import {DatabaseSync} from 'node:sqlite';
import {createHash,randomBytes} from 'node:crypto';
import worker from './cloudflare/worker.mjs';
import backend from './cloudflare/p05_backend.mjs';
import {nativeStart,nativeCallback,nativeExchange,nativeTransport} from './cloudflare/native.mjs';
import {attachmentApi} from './cloudflare/attachments.mjs';
const origin='https://ali-baba-hr-v050-dev.alibabasupermarket13.workers.dev';
const rand=()=>randomBytes(32).toString('base64url');
const hex=s=>createHash('sha256').update(s).digest('hex');
const form=(path,body,headers={})=>new Request(origin+path,{method:'POST',headers:{'Content-Type':'application/x-www-form-urlencoded',...headers},body:new URLSearchParams(body)});
const aid='12345678-1234-1234-1234-123456789abc',fid='12345678-1234-1234-1234-123456789abd',other='12345678-1234-1234-1234-123456789abe';
function setup(){
 const db=new DatabaseSync(':memory:');
 db.exec(`CREATE TABLE hr_access_allowlist(id TEXT PRIMARY KEY, enabled INTEGER,google_sub TEXT);CREATE TABLE hr_users(id TEXT PRIMARY KEY,allowlist_id TEXT,google_sub TEXT);CREATE TABLE hr_sessions(token_hash TEXT PRIMARY KEY,user_id TEXT,expires_at_ms INTEGER,revoked_at_ms INTEGER);INSERT INTO hr_access_allowlist VALUES('a',1,'google');INSERT INTO hr_users VALUES('u','a','google');`);
 const env={P01_TOKEN_KEY:randomBytes(32).toString('hex'),DB:{prepare(sql){return {bind(...args){return {first:async()=>db.prepare(sql).get(...args)}}}}}};
 const raw=rand(),oauth=rand(),verifier=rand(),state=rand(),challenge=createHash('sha256').update(verifier).digest('base64url');
 db.prepare('INSERT INTO hr_sessions VALUES(?,?,?,NULL)').run(hex(raw),'u',Date.now()+3600000);
 const fake={fetch:async req=>{
  if(new URL(req.url).pathname==='/staff/login')return new Response(null,{status:303,headers:{Location:'https://accounts.google.com/o/oauth2/v2/auth?state='+oauth,'Set-Cookie':'__Host-hrlogin='+oauth+'; Path=/; HttpOnly'}});
  return new Response(null,{status:303,headers:{Location:'/staff','Set-Cookie':'__Host-hrsession='+raw+'; Path=/; HttpOnly'}});
 }};
 async function ticket(){
  const start=await nativeStart(form('/native/start',{challenge,state,port:'51234'},{Origin:origin}),env,fake);
  assert.equal(start.status,303);const ck=start.headers.getSetCookie().find(s=>s.startsWith('__Host-hrnative=')).split(';')[0];
  const r=await nativeCallback(new Request(origin+'/oauth/staff/callback?state='+oauth,{headers:{Cookie:ck}}),env,fake);
  assert.equal(r.status,303);assert.ok(!r.headers.getSetCookie().some(s=>s.startsWith('__Host-hrsession=')));assert.ok(!r.headers.get('location').includes(raw));
  const url=new URL(r.headers.get('Location'));assert.equal(url.origin,'http://127.0.0.1:51234');assert.equal(url.searchParams.get('state'),state);return url.searchParams.get('ticket');
 }
 return {db,env,raw,state,verifier,challenge,fake,ticket};
}
test('native start requires explicit same-origin POST and validated loopback parameters',async()=>{
 const s=setup();try{
  const q={challenge:s.challenge,state:s.state,port:'51234'};
  const page=await nativeStart(new Request(origin+'/native/start?'+new URLSearchParams(q)),s.env,s.fake);assert.equal(page.status,200);assert.match(await page.text(),/Continue only/);assert.match(page.headers.get('Content-Security-Policy'),/form-action 'self' https:\/\/accounts\.google\.com;/);const post=await nativeStart(form('/native/start',q,{Origin:origin}),s.env,s.fake);assert.equal(post.status,303);assert.equal(new URL(post.headers.get('Location')).origin,'https://accounts.google.com');
  assert.equal((await nativeStart(form('/native/start',q),s.env,s.fake)).status,403);
  assert.equal((await nativeStart(form('/native/start',{...q,port:'https://evil.invalid'},{Origin:origin}),s.env,s.fake)).status,400);
 }finally{s.db.close()}
});
test('sealed handoff rotates actual SQLite session once; old token and replay denied',async()=>{
 const s=setup();try{const ticket=await s.ticket();const body={ticket,state:s.state,verifier:s.verifier};
  const wrong=await nativeExchange(form('/api/v1/native/exchange',{...body,verifier:rand()}),s.env);assert.equal(wrong.status,403);
  const tamper=await nativeExchange(form('/api/v1/native/exchange',{...body,ticket:ticket.slice(0,20)+'!'+ticket.slice(21)}),s.env);assert.equal(tamper.status,403);
  const cross=await nativeExchange(form('/api/v1/native/exchange',body,{Origin:origin}),s.env);assert.equal(cross.status,403);
  const r=await nativeExchange(form('/api/v1/native/exchange',body),s.env);assert.equal(r.status,200);const {token}=await r.json();assert.notEqual(token,s.raw);assert.equal(s.db.prepare('SELECT token_hash FROM hr_sessions').get().token_hash,hex(token));
  assert.equal((await nativeExchange(form('/api/v1/native/exchange',body),s.env)).status,403);
 }finally{s.db.close()}
});
test('disabled account, revoked session, and expired session cannot exchange',async()=>{
 for(const sql of ['UPDATE hr_access_allowlist SET enabled=0','UPDATE hr_sessions SET revoked_at_ms=1','UPDATE hr_sessions SET expires_at_ms=1']){
  const s=setup();try{const ticket=await s.ticket();s.db.exec(sql);assert.equal((await nativeExchange(form('/api/v1/native/exchange',{ticket,state:s.state,verifier:s.verifier}),s.env)).status,403);}finally{s.db.close()}
 }
});
test('native bearer is isolated to allowlisted methods and never accepts ambient cookies or browser origin',()=>{
 const token=rand(),auth={Authorization:'Bearer '+token};
 const req=nativeTransport(new Request(origin+'/api/v1/me',{headers:auth}));assert.equal(req.headers.get('Cookie'),'__Host-hrsession='+token);assert.equal(req.headers.get('Authorization'),null);
 for(const [path,method,headers] of [['/staff/accounts','GET',auth],['/api/v1/me','POST',auth],['/api/v1/me','GET',{...auth,Origin:origin}],['/api/v1/me','GET',{...auth,Cookie:'a=b'}]])assert.equal(nativeTransport(new Request(origin+path,{method,headers})),null);
 const write=nativeTransport(form('/api/v1/application/change',{action:'edit'},auth));assert.equal(write.headers.get('Origin'),origin);
});
test('actual anonymous attachment metadata and content are rejected without DB access',async()=>{
 for(const path of ['/api/v1/attachments','/api/v1/attachment/content'])assert.equal((await worker.fetch(new Request(origin+path+'?id='+aid),{})).status,401);
});
test('portal attachment cannot be read under an unrelated application; staff route retains scope',async()=>{
 const fake={fetch:async r=>{const u=new URL(r.url);if(u.pathname==='/api/v1/me')return Response.json({status:'PASS',role:'hr'});if(u.pathname==='/api/v1/application')return Response.json({status:'PASS',application:{id:aid,portal_submission_id:fid}});assert.equal(u.pathname,'/staff/portal/cv');assert.equal(u.searchParams.get('id'),fid);return new Response('CV');}};
 for(const [file,status] of [[other,404],[fid,200]])assert.equal((await attachmentApi(new Request(origin+'/api/v1/attachment/content?kind=portal&id='+aid+'&file='+file),{},fake)).status,status);
});
test('metadata contains opaque ids only, excludes Drive ids and retired/pending rows by SQL',async()=>{
 const fake={fetch:async r=>new URL(r.url).pathname==='/api/v1/me'?Response.json({status:'PASS',role:'hr'}):Response.json({status:'PASS',application:{id:aid,portal_submission_id:fid}})};
 const env={DB:{prepare(sql){assert.doesNotMatch(sql,/drive_id/);if(sql.includes('hr_attachments')){assert.match(sql,/ready_at_ms IS NOT NULL AND retired_at_ms IS NULL/);return{bind:x=>({all:async()=>({results:[{id:other,filename:'file.png',mime_type:'image/png',size_bytes:20}]})})}}return{bind:x=>({first:async()=>({filename:'cv.pdf',mime_type:'application/pdf',size_bytes:100})})}}}};
 const r=await attachmentApi(new Request(origin+'/api/v1/attachments?id='+aid),env,fake);assert.equal(r.status,200);assert.deepEqual((await r.json()).items.map(x=>x.kind),['staff','portal']);
});
