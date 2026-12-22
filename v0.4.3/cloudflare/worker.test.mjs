import test from 'node:test';
import assert from 'node:assert/strict';
import { DatabaseSync } from 'node:sqlite';
import { readFileSync } from 'node:fs';
import worker from './worker.mjs';
const O='https://recruitment.example.test';
const ID='oauth-client-synthetic';
const A='__Host-ali-hr-oauth', S='__Host-ali-hr-session';
const db=new DatabaseSync(':memory:'); db.exec(readFileSync(new URL('./schema.sql',import.meta.url),'utf8'));
const D1={prepare(sql){return{bind(...args){return{first:async()=>db.prepare(sql).get(...args)||null,run:async()=>({meta:{changes:Number(db.prepare(sql).run(...args).changes)}})}}}},async batch(stmts){db.exec('BEGIN');try{const r=[];for(const s of stmts)r.push(await s.run());db.exec('COMMIT');return r;}catch(e){db.exec('ROLLBACK');throw e;}}};
const env={HR_APP_ORIGIN:O,HR_COMPANY_NAME:'Synthetic HR',HR_SOURCE_SPREADSHEET_ID:'source-sheet-synthetic',HR_RECORDS_SPREADSHEET_ID:'records-sheet-synthetic',GOOGLE_CLIENT_ID:ID,GOOGLE_CLIENT_SECRET:'test-secret',SESSION_KEY:Buffer.alloc(32,7).toString('base64'),SESSIONS:D1};
let deny=false, denyHr=false, tokenError=null, omitRefresh=false, tokenCalls=0, refreshCalls=0, refreshInvalid=false, nextExpiry=3600;
globalThis.fetch=async (url,init)=>{url=String(url);if(url==='https://oauth2.googleapis.com/token'){tokenCalls++;const body=new URLSearchParams(init.body);assert.equal(body.get('client_secret'),'test-secret');if(body.get('grant_type')==='refresh_token'){refreshCalls++;assert.equal(body.get('refresh_token'),'refresh-test');if(refreshInvalid)return Response.json({error:'invalid_grant'},{status:400});return Response.json({access_token:'access-new',expires_in:3600});}if(tokenError)return Response.json({error:tokenError,error_description:'private diagnostic content'},{status:400});assert.equal(body.get('code'),'test-code');assert.equal(body.get('redirect_uri'),O+'/auth/callback');assert.ok(body.get('code_verifier'));return Response.json({access_token:'access-test',...(omitRefresh?{}:{refresh_token:'refresh-test'}),expires_in:nextExpiry});}assert.match(init.headers.Authorization,/^Bearer access-(test|new)$/);if(url.includes('/drive/v3/about'))return Response.json({user:{me:true,permissionId:'id-test',displayName:'Test <Name>',emailAddress:'test@example.test'}});if(url.includes('/spreadsheets/'))return (deny||(denyHr&&url.includes(env.HR_RECORDS_SPREADSHEET_ID)))?Response.json({}, {status:403}):Response.json({spreadsheetId:'ok'});throw Error('Unexpected outbound request');};
const req=(path,method='GET',cookies='',origin=O)=>worker.fetch(new Request(O+path,{method,headers:{...(method==='POST'?{Origin:origin}:{}),...(cookies?{Cookie:cookies}:{})}}),env);
const getCookie=(r,name)=>r.headers.getSetCookie().find(c=>c.startsWith(name+'=')).split(';')[0];
async function start(){const r=await req('/auth/login','POST');assert.equal(r.status,303);const u=new URL(r.headers.get('Location'));assert.equal(u.origin,'https://accounts.google.com');assert.equal(u.searchParams.get('access_type'),'offline');assert.equal(u.searchParams.get('code_challenge_method'),'S256');return {state:u.searchParams.get('state'),cookie:getCookie(r,A),challenge:u.searchParams.get('code_challenge')};}
const finish=(a, state=a.state)=>req('/auth/callback?code=test-code&state='+state,'GET',a.cookie);
test('authentication acceptance with SQLite-backed mock',async t=>{
 await t.test('unauthenticated access and security headers',async()=>{const r=await req('/auth/session');assert.deepEqual(await r.json(),{connected:false});assert.match(r.headers.get('Cache-Control'),/no-store/);assert.equal((await req('/api/applicants')).status,404);assert.equal((await req('/auth/login','POST','','https://evil.example')).status,403);});
 await t.test('HTML form preserves same-origin Origin and rejects null or foreign POSTs',async()=>{const r=await req('/');assert.equal(r.headers.get('Referrer-Policy'),'same-origin');assert.match(r.headers.get('Content-Security-Policy'),/form-action 'self' https:\/\/accounts.google.com/);assert.equal((await req('/auth/session')).headers.get('Referrer-Policy'),'no-referrer');for(const path of ['/auth/login','/auth/logout']){assert.equal((await req(path,'POST','','null')).status,403);assert.equal((await req(path,'POST','','https://evil.example')).status,403);}const a=await req('/auth/login','POST');assert.equal(a.status,303);assert.equal(a.headers.get('Referrer-Policy'),'no-referrer');});
 await t.test('state mismatch cannot exchange a code',async()=>{const a=await start(), before=tokenCalls;const r=await finish(a,'bad');assert.equal(r.headers.get('Location'),'/?auth=invalid');assert.equal(tokenCalls,before);});
 await t.test('access denied when either spreadsheet is inaccessible',async()=>{const a=await start();deny=true;const r=await finish(a);deny=false;assert.equal(r.headers.get('Location'),'/?auth=source_sheet_forbidden');assert.equal(db.prepare('SELECT COUNT(*) n FROM sessions').get().n,0);});
 let cookie;
 await t.test('login, opaque secure cookie, encryption, restore, no token exposure',async()=>{const a=await start();const r=await finish(a);assert.equal(r.headers.get('Location'),'/');cookie=getCookie(r,S);const header=r.headers.getSetCookie().find(c=>c.startsWith(S+'='));assert.match(header,/Secure; HttpOnly; SameSite=Lax/);assert.doesNotMatch(header,/refresh-test|access-test/);const row=db.prepare('SELECT * FROM sessions').get();assert.doesNotMatch(row.sealed,/refresh-test|access-test|test@example/);const status=await req('/auth/session','GET',cookie),body=await status.json();assert.equal(body.connected,true);assert.equal(body.user.emailAddress,'test@example.test');assert.doesNotMatch(JSON.stringify(body),/refresh-test|access-test/);const html=await (await req('/','GET',cookie)).text();assert.match(html,/Test &lt;Name&gt;/);assert.doesNotMatch(html,/Test <Name>/);assert.equal((await finish(a)).headers.get('Location'),'/?auth=attempt_expired');});
 await t.test('logout protected by origin and removes session',async()=>{assert.equal((await req('/auth/logout','POST',cookie,'https://evil.example')).status,403);assert.equal((await req('/auth/logout','POST',cookie)).status,303);assert.equal((await (await req('/auth/session','GET',cookie)).json()).connected,false);});
 await t.test('refresh stays on server and session survives browser reload',async()=>{nextExpiry=1;const a=await start(),r=await finish(a);cookie=getCookie(r,S);const status=await req('/auth/session','GET',cookie);assert.equal((await status.json()).connected,true);assert.equal(refreshCalls,1);assert.equal((await (await req('/auth/session','GET',cookie)).json()).connected,true);assert.equal(refreshCalls,1);});
 await t.test('revoked refresh token removes session',async()=>{await req('/auth/logout','POST',cookie);const a=await start(),r=await finish(a);cookie=getCookie(r,S);refreshInvalid=true;assert.equal((await req('/auth/session','GET',cookie)).status,401);assert.equal((await (await req('/auth/session','GET',cookie)).json()).connected,false);});
});

test('callback diagnostics are specific and do not expose raw errors',async t=>{
 await t.test('invalid client is identified without raw Google response',async()=>{const a=await start();tokenError='invalid_client';const r=await finish(a);tokenError=null;assert.equal(r.headers.get('Location'),'/?auth=oauth_client');const html=await (await req(r.headers.get('Location'))).text();assert.match(html,/Diagnostic code: oauth_client/);assert.doesNotMatch(html,/private diagnostic content|test-secret/);});
 await t.test('HR sheet denial is distinct from original sheet denial',async()=>{const a=await start();denyHr=true;const r=await finish(a);denyHr=false;assert.equal(r.headers.get('Location'),'/?auth=hr_sheet_forbidden');});
 await t.test('missing refresh token is not silently ignored',async()=>{const a=await start();omitRefresh=true;const r=await finish(a);omitRefresh=false;assert.equal(r.headers.get('Location'),'/?auth=no_refresh_token');});
 await t.test('invalid encryption key fails closed',async()=>{const a=await start(),old=env.SESSION_KEY;env.SESSION_KEY='not-valid!';try{const r=await finish(a);assert.equal(r.headers.get('Location'),'/?auth=session_encryption');}finally{env.SESSION_KEY=old;}});
 await t.test('failed D1 write is reported without exposing exception',async()=>{const a=await start(),old=D1.batch;D1.batch=async()=>{throw new Error('private db exception')};try{const r=await finish(a);assert.equal(r.headers.get('Location'),'/?auth=session_database');assert.doesNotMatch(await (await req(r.headers.get('Location'))).text(),/private db exception/);}finally{D1.batch=old;}});
 assert.equal(db.prepare('SELECT COUNT(*) n FROM sessions').get().n,0);
});

test('legacy Cloudflare fetch compatibility and fail-closed upstream redirects',async t=>{
 const original=globalThis.fetch;refreshInvalid=false;nextExpiry=3600;
 await t.test('token and Google API requests work without fetch_redirect_error flag',async()=>{
  let calls=0;
  globalThis.fetch=async (url,init)=>{calls++;if(init.redirect==='error')throw new TypeError('unsupported redirect option');assert.equal(init.redirect,'manual');if(String(url).includes('/token'))assert.equal(typeof init.body,'string');return original(url,init);};
  try{const a=await start(),r=await finish(a);assert.equal(r.headers.get('Location'),'/');const c=getCookie(r,S);assert.equal((await(await req('/auth/session','GET',c)).json()).connected,true);assert.ok(calls>=4);await req('/auth/logout','POST',c);}finally{globalThis.fetch=original;}
 });
 await t.test('reject upstream redirect without following or exposing credentials',async()=>{
  let calls=0;globalThis.fetch=async (url,init)=>{calls++;assert.equal(init.redirect,'manual');return new Response(null,{status:302,headers:{Location:'https://untrusted.example/collect'}});};
  try{const a=await start(),r=await finish(a);assert.equal(r.headers.get('Location'),'/?auth=upstream_redirect');assert.equal(calls,1);assert.equal(db.prepare('SELECT COUNT(*) n FROM sessions').get().n,0);}finally{globalThis.fetch=original;}
 });
 await t.test('network failure has a safe specific code',async()=>{
  globalThis.fetch=async()=>{throw new TypeError('private details test-secret');};
  try{const r=await finish(await start());assert.equal(r.headers.get('Location'),'/?auth=token_network');assert.doesNotMatch(await(await req(r.headers.get('Location'))).text(),/test-secret|private details/);}finally{globalThis.fetch=original;}
 });
 await t.test('unreadable success response gets specific code',async()=>{
  globalThis.fetch=async()=>new Response('not json',{status:200});
  try{const r=await finish(await start());assert.equal(r.headers.get('Location'),'/?auth=token_response');}finally{globalThis.fetch=original;}
 });
});

test('forms proxy keeps public requests same-origin and signs staff calls',async()=>{
 const original=globalThis.fetch,formsEnv={...env,HR_FORMS_ORIGIN:'https://forms.example.test',HR_FORMS_HMAC_SECRET:'unit-test-shared-secret-32-bytes'};
 const rejected=await worker.fetch(new Request(O+'/api/forms/staff/forms',{headers:{'X-HR-Request':'1'}}),formsEnv);assert.equal(rejected.status,401);
 const cross=await worker.fetch(new Request(O+'/api/forms/public/forms',{headers:{'X-HR-Request':'1',Origin:'https://attacker.example'}}),formsEnv);assert.equal(cross.status,403);
 const publicResponse=await worker.fetch(new Request(O+'/api/forms/public/forms',{headers:{'X-HR-Request':'1'}}),formsEnv);assert.equal(publicResponse.status,503);assert.equal((await publicResponse.json()).error,'forms_backend_unavailable');
 const auth=await start(),signed=await finish(auth),cookie=getCookie(signed,S),body=JSON.stringify({form:{id:'test'}});let observed;
 globalThis.fetch=async(url,init)=>{if(String(url)==='https://forms.example.test/api/staff/forms'){observed={url:String(url),init};return Response.json({status:'PASS',form:{id:'test'}},{status:201});}return original(url,init);};
 try{const response=await worker.fetch(new Request(O+'/api/forms/staff/forms',{method:'POST',headers:{Cookie:cookie,Origin:O,'X-HR-Request':'1','Content-Type':'application/json'},body}),formsEnv);assert.equal(response.status,201);assert.equal((await response.json()).form.id,'test');assert.equal(observed.init.redirect,'error');const ts=observed.init.headers['X-HR-Timestamp'],principal=observed.init.headers['X-HR-Principal'],signature=observed.init.headers['X-HR-Signature'],expected=(await crypto.subtle.sign('HMAC',await crypto.subtle.importKey('raw',new TextEncoder().encode(formsEnv.HR_FORMS_HMAC_SECRET),{name:'HMAC',hash:'SHA-256'},false,['sign']),new TextEncoder().encode(`${ts}\nPOST\n/api/staff/forms\n${principal}\n${body}`)));assert.equal(signature,Array.from(new Uint8Array(expected),b=>b.toString(16).padStart(2,'0')).join(''));}
 finally{globalThis.fetch=original;await req('/auth/logout','POST',cookie);}
});

test('deployment origin, company name and sheet IDs come from Worker configuration',async()=>{
 const alternate={...env,HR_APP_ORIGIN:'https://recruitment-alt.example.test',HR_COMPANY_NAME:'Synthetic Company'};
 const allowed=await worker.fetch(new Request(alternate.HR_APP_ORIGIN+'/'),alternate);
 assert.equal(allowed.status,200);assert.match(await allowed.text(),/Synthetic Company Recruitment/);
 assert.equal((await worker.fetch(new Request(O+'/'),alternate)).status,404);
});

test('recruitment snapshot, same-origin and authenticated',async t=>{
 const original=globalThis.fetch;let reads=[];refreshInvalid=false;nextExpiry=3600;
 globalThis.fetch=async (url,init)=>{
  const u=new URL(url);
  if(u.pathname.includes('/values/')){
   reads.push(u);assert.equal(init.method,undefined);assert.match(init.headers.Authorization,/^Bearer access-(test|new)$/);
   const range=decodeURIComponent(u.pathname.split('/values/')[1]);
   if(range==="'Form Responses 1'!A:EB"){assert.equal(u.searchParams.get('valueRenderOption'),'FORMATTED_VALUE');return Response.json({values:[['Timestamp'],['test']]});}
   assert.equal(range,"'App Journal'!A:H");assert.equal(u.searchParams.get('valueRenderOption'),'UNFORMATTED_VALUE');return Response.json({values:[['Event ID']]});
  }return original(url,init);
 };
 const api=(path,cookie='',extra={},method='GET')=>worker.fetch(new Request(O+path,{method,headers:{Cookie:cookie,'X-HR-Request':'1',...extra}}),env);
 try{
  await t.test('no session and cross-origin are denied without Google reads',async()=>{assert.equal((await api('/api/snapshot')).status,401);assert.equal((await api('/api/snapshot','',{Origin:'https://evil.example'})).status,403);assert.equal((await req('/api/snapshot')).status,403);assert.equal(reads.length,0);});
  const c=getCookie(await finish(await start()),S);
  await t.test('only exact ranges and render modes, no token and no caching',async()=>{const r=await api('/api/snapshot',c,{'Sec-Fetch-Site':'same-origin'});assert.equal(r.status,200,await r.clone().text());assert.match(r.headers.get('Cache-Control'),/no-store/);const d=await r.json();assert.deepEqual(d.applications.values,[['Timestamp'],['test']]);assert.deepEqual(d.journal.values,[['Event ID']]);assert.equal(d.user.emailAddress,'test@example.test');assert.doesNotMatch(JSON.stringify(d),/access-test|refresh-test|test-secret/);assert.equal(reads.length,2);});
  await t.test('no generic proxy or arbitrary snapshot writes',async()=>{assert.equal((await api('/api/snapshot',c,{Origin:O},'POST')).status,404);assert.equal((await api('/api/journal/append',c,{Origin:O},'POST')).status,415);assert.equal((await api('/api/drive',c)).status,404);});
  await t.test('sheet authorization denial is fail closed',async()=>{denyHr=true;try{assert.equal((await api('/api/snapshot',c)).status,403);}finally{denyHr=false;}});
  const c2=getCookie(await finish(await start()),S);
  await t.test('API logout requires same-origin and invalidates session',async()=>{assert.equal((await api('/api/logout',c2,{Origin:'https://evil.example'},'POST')).status,403);assert.equal((await api('/api/logout',c2,{Origin:O},'POST')).status,200);assert.equal((await api('/api/snapshot',c2)).status,401);});
  await t.test('static Flutter assets do not bypass API route guards',async()=>{const fake={...env,ASSETS:{fetch:async()=>new Response('<html>Flutter test</html>',{headers:{'Content-Type':'text/html'}})}};const r=await worker.fetch(new Request(O+'/'),fake);assert.equal(r.status,200);assert.match(await r.text(),/Flutter test/);assert.equal((await worker.fetch(new Request(O+'/api/other'),fake)).status,404);assert.equal((await worker.fetch(new Request(O+'/api/snapshot'),fake)).status,403);});
 }finally{globalThis.fetch=original;}
});

test('Web writes and CVs use the existing HR journal and fixed Google endpoints',async t=>{
 const original=globalThis.fetch;
 const HEADER=['Event ID','Applicant ID','Parent revision','Part index','Part count','Payload JSON','Recorded UTC','Schema'];
 const sourceId=env.HR_SOURCE_SPREADSHEET_ID;
 const hrId=env.HR_RECORDS_SPREADSHEET_ID;
 const app='M-11111111-1111-4111-8111-111111111111';
 const uid=n=>`00000000-0000-4000-8000-${String(n).padStart(12,'0')}`;
 const cvId='mockPrivateCv12345',formCvId='mockOriginalCv12345';
 const rows=[HEADER],form=[['Timestamp','CV Link'],['12/14/2026 12:00:00',`https://drive.google.com/open?id=${formCvId}`]];
 let writes=0,driveReads=0,writeDenied=false,downloadDenied=false,race=false;
 refreshInvalid=false;nextExpiry=3600;
 globalThis.fetch=async(url,init)=>{
  const u=new URL(url);
  if(u.host==='sheets.googleapis.com'&&u.pathname.includes('/values/')){
   assert.match(init.headers.Authorization,/^Bearer access-(test|new)$/);
   const sheet=u.pathname.split('/')[3],range=decodeURIComponent(u.pathname.split('/values/')[1]);
   if(init.method==='POST'){
    assert.equal(sheet,hrId);assert.equal(range,"'App Journal'!A:H:append");assert.equal(u.searchParams.get('valueInputOption'),'RAW');assert.equal(u.searchParams.get('insertDataOption'),'INSERT_ROWS');
    if(writeDenied)return Response.json({}, {status:403});
    const b=JSON.parse(init.body);assert.equal(b.majorDimension,'ROWS');writes++;
    if(race){race=false;const p=JSON.parse(b.values.map(r=>r[5]).join(''));p.notes='Other device won';rows.push([uid(99),p.id,b.values[0][2],0,1,JSON.stringify(p),'2026-12-14',1]);}
    rows.push(...b.values);return Response.json({updates:{updatedRows:b.values.length}});
   }
   if(sheet===sourceId){assert.equal(range,"'Form Responses 1'!A:EB");return Response.json({values:form});}
   assert.equal(sheet,hrId);assert.equal(range,"'App Journal'!A:H");return Response.json({values:rows});
  }
  if(u.host==='www.googleapis.com'&&u.pathname.startsWith('/drive/v3/files/')){
   driveReads++;assert.ok([cvId,formCvId].includes(u.pathname.split('/')[4]));assert.match(init.headers.Authorization,/^Bearer access-(test|new)$/);
   if(u.searchParams.get('alt')==='media')return new Response('%PDF-1.4\nmock data',{headers:{'Content-Type':'application/pdf'}});
   return Response.json({name:'CV.pdf',mimeType:'application/pdf',size:'18',capabilities:{canDownload:!downloadDenied}});
  }
  return original(url,init);
 };
 const c=getCookie(await finish(await start()),S);
 const api=(path,{method='GET',body,origin=O,cookie=c}={})=>worker.fetch(new Request(O+path,{method,headers:{Cookie:cookie,'X-HR-Request':'1',...(method==='POST'?{Origin:origin,'Content-Type':'application/json'}:{})},...(body?{body:JSON.stringify(body)}:{})}),env);
 const event=(n,parent,fields={})=>({id:uid(n),applicant:app,parent,record:{id:app,en:'Synthetic applicant',source:'manual',state:'new',...fields,auditV1:{eventId:uid(n),actorId:'id-test',actorEmail:'test@example.test',actorName:'Test <Name>',kind:'update',changes:[]}}});
 const append=(e,opts={})=>api('/api/journal/append',{method:'POST',body:e,...opts});
 try{
  await t.test('anonymous, foreign origin and spoofed audit identity cannot write',async()=>{
   assert.equal((await append(event(1,''),{cookie:''})).status,401);
   assert.equal((await append(event(1,''),{origin:'https://evil.test'})).status,403);
   const forged=event(1,'');forged.record.auditV1.actorEmail='someone@else.test';assert.equal((await append(forged)).status,409);assert.equal(writes,0);
  });
  await t.test('append Unicode multipart event exactly once and read the same journal',async()=>{
   const e=event(1,'',{notes:'مرحبا 🧾'.repeat(6000),cvLinks:[`https://drive.google.com/file/d/${cvId}/view`]});
   assert.equal((await (await append(e)).json()).appended,true);assert.ok(rows.length>2);assert.ok(rows.slice(1).every(r=>r[5].length<=30001));
   const reconstructed=JSON.parse(rows.slice(1).map(r=>r[5]).join(''));assert.equal(reconstructed.notes,e.record.notes);
   const r=await append(e);assert.deepEqual(await r.json(),{appended:false,conflict:false,alreadyRecorded:true});assert.equal(writes,1);
   const jr=await api('/api/journal');assert.equal(jr.status,200);assert.match(jr.headers.get('Cache-Control'),/no-store/);assert.deepEqual((await jr.json()).values,rows);
  });
  await t.test('event ID reuse and stale parent are blocked before any write',async()=>{
   assert.equal((await append(event(1,'',{notes:'changed payload'}))).status,409);
   assert.deepEqual(await (await append(event(2,''))).json(),{appended:false,conflict:true});assert.equal(writes,1);
  });
  await t.test('Google write permission denial does not report success',async()=>{
   writeDenied=true;try{assert.equal((await append(event(2,uid(1)))).status,403);assert.equal(writes,1);}finally{writeDenied=false;}
  });
  await t.test('only linked Drive CVs are returned, with no token, no cache and download policy',async()=>{
   const before=driveReads;assert.equal((await api('/api/cv/notLinkedFile123')).status,404);assert.equal(driveReads,before);
   for(const id of [cvId,formCvId]){const r=await api('/api/cv/'+id);assert.equal(r.status,200);assert.equal(r.headers.get('X-HR-Filename'),'CV.pdf');assert.match(r.headers.get('Cache-Control'),/no-store/);assert.equal(await r.text(),'%PDF-1.4\nmock data');}
   downloadDenied=true;try{assert.equal((await api('/api/cv/'+cvId)).status,403);}finally{downloadDenied=false;}
   assert.equal((await api('/api/cv/'+cvId,{cookie:''})).status,401);
  });
  await t.test('archive, trash, restore and tombstone enforce ordered lifecycle',async()=>{
   const archivedAt=new Date().toISOString(),deletedAt=new Date().toISOString();
   assert.equal((await (await append(event(2,uid(1),{archivedAt}))).json()).appended,true);
   assert.equal((await (await append(event(3,uid(2),{archivedAt,deletedAt,trashAction:'delete'}))).json()).appended,true);
   assert.equal((await (await append(event(4,uid(3),{archivedAt}))).json()).conflict,true);
   assert.equal((await (await append(event(5,uid(3),{archivedAt,deletedAt:'',trashAction:'restore'}))).json()).appended,true);
   assert.equal((await (await append(event(6,uid(5),{archivedAt,deletedAt,trashAction:'delete'}))).json()).appended,true);
   assert.equal((await (await append(event(7,uid(6),{en:'',purgedAt:deletedAt,deletedAt,trashAction:'expire'}))).json()).conflict,true);
   assert.equal((await (await append(event(8,uid(6),{en:'',purgedAt:deletedAt,deletedAt,trashAction:'purge'}))).json()).appended,true);
   assert.equal((await (await append(event(9,uid(8),{archivedAt}))).json()).conflict,true);
  });
  await t.test('a concurrent Windows event wins by order; retry of rejected Web event is a conflict',async()=>{
   const another='M-22222222-2222-4222-8222-222222222222';
   const e=event(10,'');e.applicant=another;e.record.id=another;
   race=true;assert.equal((await (await append(e)).json()).appended,true);
   const r=await append(e);assert.deepEqual(await r.json(),{appended:false,conflict:true,alreadyRecorded:true});
  });
  await t.test('journal capacity and malformed rows fail closed without adding events',async()=>{
   const e=event(11,'');e.applicant='M-33333333-3333-4333-8333-333333333333';e.record.id=e.applicant;
   const before=writes;rows.push(['invalid']);try{assert.equal((await append(e)).status,502);}finally{rows.pop();}
   assert.equal(writes,before);
   const big=event(12,'',{notes:'x'.repeat(7400000)});big.applicant='M-44444444-4444-4444-8444-444444444444';big.record.id=big.applicant;
   const old=rows.length;const filler=event(13,'',{notes:'x'.repeat(1100000)});filler.applicant='M-55555555-5555-4555-8555-555555555555';filler.record.id=filler.applicant;const raw=JSON.stringify(filler.record);const parts=raw.match(/.{1,30000}/gs);rows.push(...parts.map((part,i)=>[filler.id,filler.applicant,'',i,parts.length,part,'2026-12-14',1]));
   try{const result=await append(big);assert.equal(result.status,413);assert.equal((await result.json()).error,'journal_capacity');}finally{rows.splice(old);}
   assert.equal(writes,before);
  });
 }finally{globalThis.fetch=original;}
});
