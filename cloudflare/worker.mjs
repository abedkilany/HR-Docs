// P06 Flutter adapter: existing P05 transactional writes retained; authenticated JSON reads added.
import {adminApi} from './admin.mjs';
import backend,{beginP07StorageReconnect} from './p05_backend.mjs';
import {nativeStart,nativeCallback,nativeExchange,nativeTransport} from './native.mjs';
import {attachmentApi} from './attachments.mjs';
import {mutationApi} from './mutations.mjs';
import {historicalApi} from './historical.mjs';
import {driveApprovalApi,drivePrepareApi,driveAccountConfirmApi} from './p07_drive_approval.mjs';
import {drivePipelineApi,driveRunnerScript,driveResumeApi} from './p07_drive_pipeline.mjs';
const ORIGIN='https://ali-baba-hr-v050-dev.alibabasupermarket13.workers.dev';
const policy="default-src 'none'; script-src 'self' 'wasm-unsafe-eval'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; font-src 'self' data:; connect-src 'self'; worker-src 'self' blob:; manifest-src 'self'; base-uri 'self'; form-action 'self'; frame-ancestors 'none'";
function headers(){return {'Cache-Control':'no-store','X-Content-Type-Options':'nosniff','Referrer-Policy':'no-referrer','X-Frame-Options':'DENY','Content-Security-Policy':policy};}
function redirect(path){return new Response(null,{status:303,headers:{...headers(),Location:path}});}
export default {
 async scheduled(controller,env,ctx){return backend.scheduled(controller,env,ctx);},
 async fetch(request,env,ctx){
  const u=new URL(request.url);
  if(u.origin!==ORIGIN)return backend.fetch(request,env,ctx);
  if(u.pathname==='/native/start')return nativeStart(request,env,backend,ctx);
  if(u.pathname==='/api/v1/native/exchange')return nativeExchange(request,env);
  if(u.pathname==='/oauth/staff/callback'&&request.method==='GET'){const r=await nativeCallback(request,env,backend,ctx);if(r)return r;}
  const native=request.headers.has('Authorization');
  request=nativeTransport(request);
  if(!request)return new Response(JSON.stringify({status:'FAIL',error:'INVALID_NATIVE_REQUEST'}),{status:403,headers:{...headers(),'Content-Type':'application/json'}});
  if(['/api/v1/history/records','/api/v1/history/record','/api/v1/history/excel','/api/v1/history/restore'].includes(u.pathname))return historicalApi(request,env,backend,ctx);
  if(u.pathname==='/staff/p07/drive/run')return drivePipelineApi(request,env);
  if(u.pathname==='/staff/p07/drive/resume')return driveResumeApi(request,env);
  if(u.pathname==='/staff/p07/drive/runner.js')return driveRunnerScript(request,env);
  if(u.pathname==='/staff/p07/drive/reconnect')return beginP07StorageReconnect(request,env);
  if(u.pathname==='/staff/p07/drive/account-confirm')return driveAccountConfirmApi(request,env);
  if(u.pathname==='/staff/p07/drive/prepare')return drivePrepareApi(request,env);
  if(u.pathname.startsWith('/api/v1/admin/'))return adminApi(request,env,backend,ctx);
  if(['/api/v1/attachment/upload','/api/v1/attachment/remove','/api/v1/application/create'].includes(u.pathname))return mutationApi(request,env,backend,ctx);
  if(['/api/v1/attachments','/api/v1/attachment/content'].includes(u.pathname))return attachmentApi(request,env,backend,ctx);
  if(u.pathname==='/staff/p07/drive')return driveApprovalApi(request,env);
  if(native&&u.pathname==='/staff/logout'){
   const r=await backend.fetch(request,env,ctx);return new Response(null,{status:r.status===303&&r.headers.get('Location')==='/staff'?204:503,headers:headers()});
  }
  if(u.pathname==='/hr'||u.pathname==='/staff/workspace')return request.method==='GET'?redirect('/hr/'):new Response(null,{status:405,headers:headers()});
  if(u.pathname.startsWith('/hr/')){
   if(!['GET','HEAD'].includes(request.method))return new Response(null,{status:405,headers:headers()});
   if(!env.ASSETS)return new Response('Flutter assets are not installed.',{status:503,headers:headers()});
   const assetUrl=new URL(request.url);assetUrl.search='';if(u.pathname==='/hr/')assetUrl.pathname='/hr/index.html';
   const asset=await env.ASSETS.fetch(new Request(assetUrl,{method:request.method}));
   if(asset.status>=300&&asset.status<400){const location=asset.headers.get('Location');if(location){const next=new URL(location,assetUrl);if(next.origin===ORIGIN&&next.pathname==='/hr/')return new Response('Flutter entry unavailable.',{status:503,headers:headers()});}return new Response('Unexpected asset redirect.',{status:503,headers:headers()});}
   const h=new Headers(asset.headers);for(const [k,v] of Object.entries(headers()))h.set(k,v);h.set('Referrer-Policy','same-origin');h.delete('Set-Cookie');
   return new Response(asset.body,{status:asset.status,headers:h});
  }
  // JSON transport for the already-authorized transactional lifecycle command.
  // Do not follow redirects or expose legacy HTML error bodies.
  if(u.pathname==='/api/v1/application/change'){
   const reply=(body,status)=>new Response(JSON.stringify(body),{status,headers:{...headers(),'Content-Type':'application/json; charset=utf-8'}});
   if(request.method!=='POST')return reply({status:'FAIL',error:'METHOD_NOT_ALLOWED'},405);
   if(request.headers.get('Origin')!==ORIGIN)return reply({status:'FAIL',error:'INVALID_REQUEST_ORIGIN'},403);
   const target=new URL('/staff/recruitment/lifecycle/change',ORIGIN);
   const response=await backend.fetch(new Request(target,request),env,ctx);
   if(response.status===303){
    const location=response.headers.get('Location')||'';
    const match=/^\/staff\/recruitment\/lifecycle\/application\?id=([a-f0-9-]{36})$/i.exec(location);
    if(match)return reply({status:'PASS',id:match[1]},200);
    return reply({status:'FAIL',error:'UNCONFIRMED_WRITE'},502);
   }
   const codes={400:'INVALID_INPUT',401:'SIGN_IN_REQUIRED',403:'FORBIDDEN',404:'NOT_FOUND',409:'CONFLICT_RELOAD',413:'INPUT_TOO_LARGE',415:'INVALID_FORM'};
   return reply({status:'FAIL',error:codes[response.status]||'UNCONFIRMED_WRITE'},response.status>=400&&response.status<=599?response.status:502);
  }
  const response=await backend.fetch(request,env,ctx);
  // After verified staff OAuth, send the browser to the new shared Flutter app.
  // Keep all cookies, original security headers and failure paths.
  if(u.pathname==='/oauth/staff/callback'&&response.status===303&&response.headers.get('Location')==='/staff'){
   const h=new Headers(response.headers);h.set('Location','/hr/');return new Response(null,{status:303,headers:h});
  }
  return response;
 }
};
