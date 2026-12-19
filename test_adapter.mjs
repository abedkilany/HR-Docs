import {test} from 'node:test';
import assert from 'node:assert/strict';
import worker from './cloudflare/worker.mjs';
import backend from './cloudflare/p05_backend.mjs';
const base='https://ali-baba-hr-v050-dev.alibabasupermarket13.workers.dev';
const request=(p,method='GET')=>new Request(base+p,{method});
test('redirect old experimental workspace to Flutter, not legacy',async()=>{
 for(const p of ['/hr','/staff/workspace']){const r=await worker.fetch(request(p),{});assert.equal(r.status,303);assert.equal(r.headers.get('location'),'/hr/');}
});
test('missing asset binding fails closed',async()=>assert.equal((await worker.fetch(request('/hr/'),{})).status,503));
test('same-origin asset receives strict local resource policy, no cookies or query',async()=>{
 const env={ASSETS:{fetch:async r=>{assert.equal(r.url,base+'/hr/index.html');return new Response('<html></html>',{headers:{'Content-Type':'text/html','Set-Cookie':'bad=1'}});}}};
 const r=await worker.fetch(request('/hr/?x=1'),env);assert.equal(r.status,200);assert.equal(r.headers.get('set-cookie'),null);assert.equal(r.headers.get('cache-control'),'no-store');assert.match(r.headers.get('content-security-policy'),/connect-src 'self'/);assert.match(r.headers.get('content-security-policy'),/frame-ancestors 'none'/);assert.equal(await r.text(),'<html></html>');
});
test('asset write rejected, no asset redirects',async()=>{
 assert.equal((await worker.fetch(request('/hr/index.html','POST'),{})).status,405);
 const env={ASSETS:{fetch:async()=>new Response(null,{status:302,headers:{Location:'https://example.com'}})}};
 assert.equal((await worker.fetch(request('/hr/'),env)).status,503);
});
test('actual P05 API authentication remains closed with no cookie',async()=>{
 for(const p of ['/api/v1/me','/api/v1/operations/applications','/api/v1/application?id=bad','/api/v1/audit']){const r=await worker.fetch(request(p),{});assert.equal(r.status,401,p);assert.equal((await r.json()).status,'UNAUTHORIZED');}
});
test('cross-origin requests rejected by actual P05 backend',async()=>assert.equal((await worker.fetch(new Request('https://example.com/hr/'),{})).status,404));
test('staff callback success redirects but preserves existing cookies; failures untouched',async()=>{
 const original=backend.fetch;
 try{backend.fetch=async()=>{const h=new Headers({Location:'/staff','Cache-Control':'no-store'});h.append('Set-Cookie','a=1; HttpOnly');h.append('Set-Cookie','b=2; HttpOnly');return new Response(null,{status:303,headers:h});};const r=await worker.fetch(request('/oauth/staff/callback'),{});assert.equal(r.headers.get('Location'),'/hr/');assert.deepEqual(r.headers.getSetCookie(),['a=1; HttpOnly','b=2; HttpOnly']);
 backend.fetch=async()=>new Response('failed',{status:403});const bad=await worker.fetch(request('/oauth/staff/callback'),{});assert.equal(bad.status,403);assert.equal(await bad.text(),'failed');}finally{backend.fetch=original;}
});
test('scheduled handler forwarded without rewriting business logic',async()=>{const original=backend.scheduled;let passed=false;const controller={},env={},ctx={};try{backend.scheduled=async(c,e,x)=>{assert.equal(c,controller);assert.equal(e,env);assert.equal(x,ctx);passed=true;};await worker.scheduled(controller,env,ctx);assert.equal(passed,true);}finally{backend.scheduled=original;}});
test('new write API denies GET, cross-origin and unauthenticated POST',async()=>{
 const p='/api/v1/application/change';
 assert.equal((await worker.fetch(request(p),{})).status,405);
 assert.equal((await worker.fetch(new Request(base+p,{method:'POST',headers:{Origin:'https://other.invalid'},body:'action=edit'}),{})).status,403);
 const r=await worker.fetch(new Request(base+p,{method:'POST',headers:{Origin:base,'Content-Type':'application/x-www-form-urlencoded'},body:'action=edit'}),{});
 assert.equal(r.status,401);assert.equal((await r.json()).error,'SIGN_IN_REQUIRED');
});
test('write transport preserves exact form body and session and maps committed redirect',async()=>{
 const original=backend.fetch;const id='12345678-1234-1234-1234-123456789abc';
 const body='id='+id+'&revision=2&request_key='+id+'&action=edit&notes=a%26b';
 try{backend.fetch=async r=>{assert.equal(new URL(r.url).pathname,'/staff/recruitment/lifecycle/change');assert.equal(r.headers.get('Origin'),base);assert.equal(r.headers.get('Cookie'),'__Host-hrsession=example');assert.equal(await r.text(),body);return new Response(null,{status:303,headers:{Location:'/staff/recruitment/lifecycle/application?id='+id}});};
 const r=await worker.fetch(new Request(base+'/api/v1/application/change',{method:'POST',headers:{Origin:base,Cookie:'__Host-hrsession=example','Content-Type':'application/x-www-form-urlencoded'},body}),{});
 assert.equal(r.status,200);assert.deepEqual(await r.json(),{status:'PASS',id});}finally{backend.fetch=original;}
});
test('conflicts, denied and unknown outcomes never become success',async()=>{
 const original=backend.fetch;
 try{for(const [status,location,expected,code] of [[409,null,409,'CONFLICT_RELOAD'],[403,null,403,'FORBIDDEN'],[503,null,503,'UNCONFIRMED_WRITE'],[303,'/staff',502,'UNCONFIRMED_WRITE'],[200,null,502,'UNCONFIRMED_WRITE']]){
 backend.fetch=async()=>new Response('untrusted error html',{status,headers:location?{Location:location}:{}});
 const r=await worker.fetch(new Request(base+'/api/v1/application/change',{method:'POST',headers:{Origin:base},body:'x=1'}),{});
 assert.equal(r.status,expected);assert.deepEqual(await r.json(),{status:'FAIL',error:code});}}finally{backend.fetch=original;}
});
