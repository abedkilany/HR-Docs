import {adminGet,adminPost} from './admin.mjs';
// Native system-browser handoff, isolated DEV only. No new D1 schema.
const enc=new TextEncoder(), dec=new TextDecoder();
const ORIGIN='https://ali-baba-hr-v050-dev.alibabasupermarket13.workers.dev';
const COOKIE='__Host-hrnative';
const random=()=>b64(crypto.getRandomValues(new Uint8Array(32)));
const valid=s=>typeof s==='string'&&/^[A-Za-z0-9_-]{43}$/.test(s);
const b64=b=>btoa(String.fromCharCode(...b)).replace(/\+/g,'-').replace(/\//g,'_').replace(/=+$/,'');
const unb64=s=>Uint8Array.from(atob(s.replace(/-/g,'+').replace(/_/g,'/')+'='.repeat((4-s.length%4)%4)),c=>c.charCodeAt(0));
const hash=async s=>new Uint8Array(await crypto.subtle.digest('SHA-256',enc.encode(s)));
const hex=async s=>Array.from(await hash(s),b=>b.toString(16).padStart(2,'0')).join('');
const cookie=(name,v,age)=>`${name}=${v}; Path=/; Secure; HttpOnly; SameSite=Lax; Max-Age=${age}`;
const readCookie=(req,name)=>{const a=(req.headers.get('Cookie')||'').split(';').map(x=>x.trim()).filter(x=>x.startsWith(name+'='));return a.length===1?a[0].slice(name.length+1):'';};
const headers={'Cache-Control':'no-store','Referrer-Policy':'no-referrer','X-Content-Type-Options':'nosniff','X-Frame-Options':'DENY','Content-Security-Policy':"default-src 'none'; form-action 'self'; base-uri 'none'; frame-ancestors 'none'"};
const reply=(body,status=200)=>new Response(JSON.stringify(body),{status,headers:{...headers,'Content-Type':'application/json; charset=utf-8'}});
const fail=(error,status=403)=>reply({status:'FAIL',error},status);
const configured=env=>/^[a-f0-9]{64}$/i.test(env.P01_TOKEN_KEY||'');
async function key(env){return crypto.subtle.importKey('raw',await hash('ali-baba-native-handoff-v1:'+env.P01_TOKEN_KEY),'AES-GCM',false,['encrypt','decrypt']);}
async function seal(env,obj,purpose){const iv=crypto.getRandomValues(new Uint8Array(12));const bytes=await crypto.subtle.encrypt({name:'AES-GCM',iv,additionalData:enc.encode(purpose)},await key(env),enc.encode(JSON.stringify(obj)));return b64(iv)+'.'+b64(new Uint8Array(bytes));}
async function open(env,token,purpose){if(typeof token!=='string'||token.length>2048||!/^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/.test(token))throw Error('invalid');const [iv,bytes]=token.split('.');const value=JSON.parse(dec.decode(await crypto.subtle.decrypt({name:'AES-GCM',iv:unb64(iv),additionalData:enc.encode(purpose)},await key(env),unb64(bytes))));if(!Number.isSafeInteger(value.exp)||value.exp<Date.now())throw Error('expired');return value;}
function params(p){const challenge=p.get('challenge'),state=p.get('state'),port=p.get('port');if(!valid(challenge)||!valid(state)||!/^\d{1,5}$/.test(port||'')||+port<1024||+port>65535)throw Error('invalid');return {challenge,state,port};}
async function boundedForm(req){if(!/^application\/x-www-form-urlencoded(?:;|$)/i.test(req.headers.get('content-type')||''))throw Error('form');const reader=req.body?.getReader();if(!reader)throw Error('body');let n=0,parts=[];try{while(true){const {done,value}=await reader.read();if(done)break;n+=value.length;if(n>4096){await reader.cancel();throw Error('size');}parts.push(value);}}finally{reader.releaseLock();}return new URLSearchParams(await new Blob(parts).text());}
function setCookies(h){if(typeof h.getSetCookie==='function')return h.getSetCookie();if(typeof h.getAll==='function')return h.getAll('Set-Cookie');throw Error('Cookie API unavailable');}
function redirect(location,cookies=[]){const h=new Headers({...headers,Location:location});for(const c of cookies)h.append('Set-Cookie',c);return new Response(null,{status:303,headers:h});}
export async function nativeStart(req,env,backend,ctx){
 if(!configured(env))return fail('NATIVE_NOT_CONFIGURED',503);
 try{
  if(req.method==='GET'){
   const p=params(new URL(req.url).searchParams);
   // Explicit browser confirmation, no auto-submit or third-party script.
   return new Response(`<!doctype html><html><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>Ali Baba HR Windows</title><h1>Ali Baba HR — Windows</h1><p>Continue only if you just requested sign-in from the Windows app.</p><p lang="ar" dir="rtl">تابع فقط إذا طلبت تسجيل الدخول من تطبيق ويندوز الآن.</p><form method="post" action="/native/start"><input type="hidden" name="challenge" value="${p.challenge}"><input type="hidden" name="state" value="${p.state}"><input type="hidden" name="port" value="${p.port}"><button>Sign in with Google / تسجيل الدخول</button></form></html>`,{headers:{...headers,'Content-Type':'text/html; charset=utf-8','Referrer-Policy':'same-origin','Content-Security-Policy':"default-src 'none'; form-action 'self' https://accounts.google.com; base-uri 'none'; frame-ancestors 'none'"}});
  }
  if(req.method!=='POST'||req.headers.get('Origin')!==ORIGIN)return fail('INVALID_ORIGIN');
  const p=params(await boundedForm(req));
  const res=await backend.fetch(new Request(ORIGIN+'/staff/login',{method:'POST',headers:{Origin:ORIGIN,'Content-Type':'application/x-www-form-urlencoded'},body:''}),env,ctx);
  if(res.status!==303)return res;
  const loc=new URL(res.headers.get('Location'));const oauth=loc.searchParams.get('state');if(loc.origin!=='https://accounts.google.com'||!valid(oauth))return fail('INVALID_LOGIN',502);
  const c=await seal(env,{...p,oauth,exp:Date.now()+600000},'native-start');
  return redirect(loc.href,[...setCookies(res.headers),cookie(COOKIE,c,600)]);
 }catch{return fail('NATIVE_START_FAILED',400);}
}
export async function nativeCallback(req,env,backend,ctx){
 const c=readCookie(req,COOKIE);if(!c)return null;
 let p;try{if(!configured(env))throw Error();p=await open(env,c,'native-start');if(p.oauth!==new URL(req.url).searchParams.get('state'))return null;}catch{return null;}
 const res=await backend.fetch(req,env,ctx);
 const clear=cookie(COOKIE,'',0);
 if(res.status!==303||res.headers.get('Location')!=='/staff'){
  const h=new Headers(res.headers);h.append('Set-Cookie',clear);return new Response(res.body,{status:res.status,headers:h});
 }
 try{
  const raw=setCookies(res.headers).find(x=>x.startsWith('__Host-hrsession='))?.split(';')[0].split('=')[1];
  if(!valid(raw))throw Error();
  // The original session secret never reaches the browser or local URL in plaintext.
  const ticket=await seal(env,{raw,challenge:p.challenge,state:p.state,exp:Date.now()+90000},'native-exchange');
  return redirect(`http://127.0.0.1:${p.port}/callback?state=${p.state}&ticket=${encodeURIComponent(ticket)}`,[clear,cookie('__Host-hrlogin','',0)]);
 }catch{return fail('NATIVE_CALLBACK_FAILED',503);}
}
export async function nativeExchange(req,env){
 if(req.method!=='POST'||req.headers.has('Origin')||req.headers.has('Cookie')||req.headers.has('Authorization'))return fail('INVALID_NATIVE_REQUEST');
 if(!configured(env))return fail('NATIVE_NOT_CONFIGURED',503);
 let p;try{const f=await boundedForm(req);p=await open(env,f.get('ticket'),'native-exchange');const verifier=f.get('verifier');if(!valid(verifier)||!valid(p.raw)||!valid(p.challenge)||!valid(p.state)||p.state!==f.get('state')||b64(await hash(verifier))!==p.challenge)throw Error();}catch{return fail('INVALID_OR_EXPIRED_TICKET');}
 try{
  const token=random(),now=Date.now();
  // Atomic rotation of the never-exposed temporary session hash; concurrent replay cannot succeed.
  const r=await env.DB.prepare(`UPDATE hr_sessions SET token_hash=? WHERE token_hash=? AND revoked_at_ms IS NULL AND expires_at_ms>? AND EXISTS(SELECT 1 FROM hr_users u JOIN hr_access_allowlist a ON a.id=u.allowlist_id WHERE u.id=hr_sessions.user_id AND a.enabled=1 AND a.google_sub=u.google_sub) RETURNING token_hash`).bind(await hex(token),await hex(p.raw),now).first();
  if(!r)return fail('INVALID_OR_USED_TICKET');
  return reply({status:'PASS',token});
 }catch{return fail('NATIVE_EXCHANGE_FAILED',503);}
}
const allowedGet=new Set([...adminGet,'/api/v1/me','/api/v1/departments','/api/v1/jobs','/api/v1/operations/applications','/api/v1/application','/api/v1/audit','/api/v1/attachments','/api/v1/attachment/content','/api/v1/history/records','/api/v1/history/record','/api/v1/history/excel']);
const allowedPost=new Set([...adminPost,'/api/v1/application/change','/api/v1/application/create','/api/v1/history/restore','/api/v1/attachment/upload','/api/v1/attachment/remove','/staff/logout']);
export function nativeTransport(req){
 if(!req.headers.has('Authorization'))return req;
 const auth=req.headers.get('Authorization')||'',token=auth.startsWith('Bearer ')?auth.slice(7):'';const path=new URL(req.url).pathname;
 if(!valid(token)||req.headers.has('Cookie')||req.headers.has('Origin')||!(req.method==='GET'&&allowedGet.has(path)||req.method==='POST'&&allowedPost.has(path)))return null;
 const h=new Headers(req.headers);h.delete('Authorization');h.set('Cookie','__Host-hrsession='+token);if(req.method==='POST')h.set('Origin',ORIGIN);
 return new Request(req,{headers:h});
}
