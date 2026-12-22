// V0.4.3 authenticated HR API; deployment values are supplied through Worker configuration.
const SCOPE = 'https://www.googleapis.com/auth/drive.readonly https://www.googleapis.com/auth/spreadsheets';
const SESSION = '__Host-ali-hr-session', ATTEMPT = '__Host-ali-hr-oauth';
const TTL = 30*86400, AUTH_TTL = 600;
const enc = new TextEncoder(), dec = new TextDecoder();
const now = () => Math.floor(Date.now()/1000);
const b64 = bytes => btoa(String.fromCharCode(...bytes)).replaceAll('+','-').replaceAll('/','_').replaceAll('=','');
const unb64 = s => Uint8Array.from(atob(s.replaceAll('-','+').replaceAll('_','/')), c => c.charCodeAt(0));
const random = () => b64(crypto.getRandomValues(new Uint8Array(32)));
const hash = async s => b64(new Uint8Array(await crypto.subtle.digest('SHA-256',enc.encode(s))));
const valid = s => typeof s==='string' && /^[A-Za-z0-9_-]{43}$/.test(s);
function cookie(req,name) { const parts=(req.headers.get('Cookie')||'').split(';').map(x=>x.trim()).filter(x=>x.startsWith(name+'=')); return parts.length===1?parts[0].slice(name.length+1):null; }
function cookieHeader(name,value,age) {return `${name}=${value}; Path=/; Max-Age=${age}; Secure; HttpOnly; SameSite=Lax`;}
function headers(type) {const html=type.startsWith('text/html');return new Headers({'Content-Type':type,'Cache-Control':'no-store, private','Pragma':'no-cache','X-Content-Type-Options':'nosniff','Referrer-Policy':html?'same-origin':'no-referrer','X-Frame-Options':'DENY','Content-Security-Policy':"default-src 'none'; style-src 'unsafe-inline'; form-action 'self'"+(html?" https://accounts.google.com":"")+"; frame-ancestors 'none'; base-uri 'none'",'Permissions-Policy':'camera=(), microphone=(), geolocation=()','X-Robots-Tag':'noindex, nofollow'});}
function reply(body,status=200,type='text/plain; charset=utf-8',cookies=[]) {const h=headers(type);for(const c of cookies) h.append('Set-Cookie',c);return new Response(body,{status,headers:h});}
function json(body,status=200,cookies=[]) {return reply(JSON.stringify(body),status,'application/json; charset=utf-8',cookies);}
function redirect(location,cookies=[]) {const h=headers('text/plain; charset=utf-8');h.set('Location',location);for(const c of cookies)h.append('Set-Cookie',c);return new Response(null,{status:303,headers:h});}
const escape = s => String(s??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
class Failure extends Error {constructor(status,code){super(code);this.status=status;this.code=code;}}
async function key(env) {const bytes=unb64(env.SESSION_KEY||'');if(bytes.length!==32)throw new Failure(503,'configuration');return crypto.subtle.importKey('raw',bytes,'AES-GCM',false,['encrypt','decrypt']);}
async function seal(env,id,data) {const iv=crypto.getRandomValues(new Uint8Array(12));const out=await crypto.subtle.encrypt({name:'AES-GCM',iv,additionalData:enc.encode(id)},await key(env),enc.encode(JSON.stringify(data)));return b64(iv)+'.'+b64(new Uint8Array(out));}
async function unseal(env,id,raw) {const [i,c]=raw.split('.');return JSON.parse(dec.decode(await crypto.subtle.decrypt({name:'AES-GCM',iv:unb64(i),additionalData:enc.encode(id)},await key(env),unb64(c))));}
function config(env) {try{const origin=new URL(env.HR_APP_ORIGIN);if(origin.protocol!=='https:'||![origin.origin,origin.origin+'/'].includes(env.HR_APP_ORIGIN)||origin.pathname!=='/'||origin.search||origin.hash)throw new Error();}catch{throw new Failure(503,'configuration');}if(!env.GOOGLE_CLIENT_ID||!env.GOOGLE_CLIENT_SECRET||!env.HR_SOURCE_SPREADSHEET_ID||!env.HR_RECORDS_SPREADSHEET_ID||!env.SESSION_KEY||!env.SESSIONS)throw new Failure(503,'configuration');}
const sheets=env=>[env.HR_SOURCE_SPREADSHEET_ID,env.HR_RECORDS_SPREADSHEET_ID];
const callback=env=>new URL('/auth/callback',env.HR_APP_ORIGIN).toString();
// Compatible with Workers that do not enable fetch_redirect_error.
// Never follow an upstream redirect carrying OAuth credentials.
async function fetchTimed(url,init={}) {
 const r=await fetch(url,{...init,redirect:'manual',signal:AbortSignal.timeout(20000)});
 if([301,302,303,307,308].includes(r.status))throw new Failure(502,'upstream_redirect');
 return r;
}
async function exchange(env,fields) {
 let r;
 try{r=await fetchTimed('https://oauth2.googleapis.com/token',{method:'POST',headers:{'Content-Type':'application/x-www-form-urlencoded'},body:new URLSearchParams({...fields,client_id:env.GOOGLE_CLIENT_ID,client_secret:env.GOOGLE_CLIENT_SECRET}).toString()});}
 catch(e){if(e instanceof Failure)throw e;throw new Failure(502,e?.name==='TimeoutError'||e?.name==='AbortError'?'token_timeout':'token_network');}
 if(!r.ok){let code='';try{code=(await r.json()).error;}catch{}const known={invalid_client:'oauth_client',unauthorized_client:'oauth_client',redirect_uri_mismatch:'oauth_redirect',invalid_grant:'reauthorize',invalid_scope:'oauth_scope'};throw new Failure(code==='invalid_grant'?401:502,Object.hasOwn(known,code)?known[code]:'google_token');}
 let t;try{t=await r.json();}catch{throw new Failure(502,'token_response');}if(!t||typeof t.access_token!=='string'||!t.access_token||!Number.isFinite(t.expires_in))throw new Failure(502,'google_token');return t;
}
async function googleGet(access,url,stage) {
 let r;try{r=await fetchTimed(url,{headers:{Authorization:'Bearer '+access,Accept:'application/json'}});}catch(e){if(e instanceof Failure)throw e;throw new Failure(502,stage+'_network');}
 if(!r.ok){const status=r.status;const suffix=status===401?'unauthorized':status===403?'forbidden':status===404?'not_found':'api_error';throw new Failure(status===401?401:status===403||status===404?403:502,stage+'_'+suffix);}
 try{return await r.json();}catch{throw new Failure(502,stage+'_response');}
}
async function identity(access,env) {
 const result=await googleGet(access,'https://www.googleapis.com/drive/v3/about?fields=user(displayName,emailAddress,permissionId,me)','drive');const u=result.user;
 if(!u||u.me!==true||!u.emailAddress||!u.permissionId)throw new Failure(403,'no_identity');
 // Check separately so the failure code identifies which sheet was inaccessible.
 await googleGet(access,'https://sheets.googleapis.com/v4/spreadsheets/'+sheets(env)[0]+'?fields=spreadsheetId','source_sheet');
 await googleGet(access,'https://sheets.googleapis.com/v4/spreadsheets/'+sheets(env)[1]+'?fields=spreadsheetId','hr_sheet');
 return {displayName:String(u.displayName||''),emailAddress:String(u.emailAddress),permissionId:String(u.permissionId)};
}
async function remove(env,id){await env.SESSIONS.prepare('DELETE FROM sessions WHERE id=?').bind(id).run();}
async function session(req,env,includeAccess=false) {
 const sid=cookie(req,SESSION);if(!valid(sid))return null;const id=await hash(sid);
 const row=await env.SESSIONS.prepare('SELECT sealed, expires FROM sessions WHERE id=?').bind(id).first();if(!row)return null;if(row.expires<=now()){await remove(env,id);return null;}
 let data=await unseal(env,id,row.sealed);
 try {
   if(data.accessExpires<=now()+120){
    const t=await exchange(env,{grant_type:'refresh_token',refresh_token:data.refresh});
    data={...data,access:t.access_token,refresh:t.refresh_token||data.refresh,accessExpires:now()+Math.floor(t.expires_in)};
    const sealed=await seal(env,id,data);
    // Compare-and-swap: do not resurrect a session after logout or overwrite concurrent refresh.
    const w=await env.SESSIONS.prepare('UPDATE sessions SET sealed=? WHERE id=? AND sealed=? AND expires>?').bind(sealed,id,row.sealed,now()).run();
    if(w.meta.changes!==1){throw new Failure(409,'session_changed');}
   }
   const user=await identity(data.access,env);
   if(user.permissionId!==data.user.permissionId)throw new Failure(403,'identity_changed');
   return {user,expires:row.expires,...(includeAccess?{access:data.access}: {})};
 }catch(e){if(e instanceof Failure&&(e.status===401||e.status===403)){await remove(env,id);}throw e;}
}
async function begin(req,env) {
 if(req.headers.get('Origin')!==env.HR_APP_ORIGIN)throw new Failure(403,'invalid_origin');
 const state=random(),verifier=random(),id=await hash(state);
 // Periodic bounded cleanup of expired rows, no applicant data stored here.
 await env.SESSIONS.batch([
   env.SESSIONS.prepare('DELETE FROM oauth_attempts WHERE expires<=?').bind(now()),
   env.SESSIONS.prepare('DELETE FROM sessions WHERE expires<=?').bind(now()),
   env.SESSIONS.prepare('INSERT INTO oauth_attempts(id,verifier,expires) VALUES(?,?,?)').bind(id,verifier,now()+AUTH_TTL)
 ]);
 const u=new URL('https://accounts.google.com/o/oauth2/v2/auth');u.search=new URLSearchParams({client_id:env.GOOGLE_CLIENT_ID,redirect_uri:callback(env),response_type:'code',scope:SCOPE,state,code_challenge:await hash(verifier),code_challenge_method:'S256',access_type:'offline',prompt:'consent select_account'});
 return redirect(u.toString(),[cookieHeader(ATTEMPT,state,AUTH_TTL)]);
}
async function finish(req,env,url) {
 const clear=cookieHeader(ATTEMPT,'',0);const state=url.searchParams.get('state'),original=cookie(req,ATTEMPT);
 if(!valid(state)||!valid(original)||state!==original)return redirect('/?auth=invalid',[clear]);
 let stage='attempt_database';
 try {
 const id=await hash(state);const attempt=await env.SESSIONS.prepare('DELETE FROM oauth_attempts WHERE id=? AND expires>? RETURNING verifier').bind(id,now()).first();
 if(!attempt)return redirect('/?auth=attempt_expired',[clear]);
 if(url.searchParams.has('error'))return redirect('/?auth=google_cancelled',[clear]);
 if(!url.searchParams.get('code'))return redirect('/?auth=missing_code',[clear]);
 stage='token_exchange';
 const t=await exchange(env,{grant_type:'authorization_code',code:url.searchParams.get('code'),redirect_uri:callback(env),code_verifier:attempt.verifier});
 if(typeof t.refresh_token!=='string'||!t.refresh_token)throw new Failure(401,'no_refresh_token');
 stage='identity_check';
 const user=await identity(t.access_token,env),sid=random(),sessionId=await hash(sid),expires=now()+TTL;
 stage='session_encryption';
 const sealed=await seal(env,sessionId,{access:t.access_token,refresh:t.refresh_token,accessExpires:now()+Math.floor(t.expires_in),user});
 stage='session_database';
 const prior=cookie(req,SESSION);const commands=[];if(valid(prior))commands.push(env.SESSIONS.prepare('DELETE FROM sessions WHERE id=?').bind(await hash(prior)));
 commands.push(env.SESSIONS.prepare('INSERT INTO sessions(id,sealed,expires) VALUES(?,?,?)').bind(sessionId,sealed,expires));await env.SESSIONS.batch(commands);
 return redirect('/',[clear,cookieHeader(SESSION,sid,TTL)]);
 }catch(e){const code=e instanceof Failure&&Object.hasOwn(notices,e.code)?e.code:stage;return redirect('/?auth='+code,[clear]);}
}
async function signout(req,env){if(req.headers.get('Origin')!==env.HR_APP_ORIGIN)throw new Failure(403,'invalid_origin');const sid=cookie(req,SESSION);if(valid(sid))await remove(env,await hash(sid));return redirect('/',[cookieHeader(SESSION,'',0),cookieHeader(ATTEMPT,'',0)]);}
function page(user,notice='',companyName='HR') {const company=escape(companyName);const content=user?`<p class="success">Google connected</p><p>${escape(user.displayName)}<br>${escape(user.emailAddress)}</p><p>Both recruitment sheets are accessible. No recruitment data was loaded or changed. <a href="/">Open workspace</a></p><form method="post" action="/auth/logout"><button>Disconnect</button></form>`:`<p>Connect with your authorized company Google account to verify secure sign-in.</p><form method="post" action="/auth/login"><button>Connect Google</button></form>`;
 return reply(`<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>${company} Recruitment · Auth check</title><style>body{margin:0;background:#f5f6f8;color:#20252e;font:16px system-ui;display:grid;min-height:100vh;place-items:center}main{max-width:520px;margin:24px;background:white;padding:36px;border:1px solid #e8ebef;border-radius:18px}h1{color:#e91e2b;font-size:26px}button{background:#e91e2b;color:white;border:0;border-radius:8px;padding:13px 24px;font:inherit;cursor:pointer}.success{color:#18724b;font-weight:700}.notice{color:#a22624}small{color:#687180}</style></head><body><main><small>V0.4.3 · Authentication check only</small><h1>${company} Recruitment</h1>${notice?`<p class="notice">${escape(notice)}</p>`:''}${content}<p><small>Session information stays on the server. This page is not the production HR interface.</small></p></main></body></html>`,200,'text/html; charset=utf-8');}
// Static diagnostic codes only: never expose Google error descriptions, secrets, or database errors.
const notices={
 invalid:'State or browser login cookie did not match. Retry from the same browser.',
 attempt_expired:'Login attempt expired or was already used.',google_cancelled:'Google returned a cancellation or authorization error.',missing_code:'Google did not return an authorization code.',
 attempt_database:'Could not consume the OAuth attempt in D1.',token_exchange:'Token exchange failed before a valid Google response was received.',
 upstream_redirect:'Google endpoint returned an unexpected redirect. It was blocked.',token_network:'Cloudflare could not reach the Google token endpoint.',token_timeout:'The Google token request timed out.',token_response:'Google returned an unreadable token response.',
 oauth_client:'Google rejected the OAuth client credentials.',oauth_redirect:'Google rejected the callback URL.',oauth_scope:'Google rejected the requested permissions.',reauthorize:'Google rejected the authorization code or grant.',google_token:'Google token endpoint returned an unsuccessful or invalid response.',no_refresh_token:'Google did not return a refresh token.',
 no_identity:'Google Drive did not return the required account identity.',identity_check:'Could not verify Google identity or spreadsheet access.',
 session_encryption:'Could not encrypt the session. Check SESSION_KEY format.',configuration:'Session encryption or Worker configuration is invalid.',session_database:'Could not save the encrypted session in D1.',
};
for(const [prefix,label] of [['drive','Google Drive identity'],['source_sheet','Original application spreadsheet'],['hr_sheet','HR management spreadsheet']]){
 for(const [suffix,msg] of [['unauthorized','authorization rejected (401)'],['forbidden','permission or API access rejected (403)'],['not_found','resource not found or hidden (404)'],['api_error','Google API error'],['network','network or timeout error'],['response','invalid Google API response']])notices[prefix+'_'+suffix]=label+': '+msg+'.';
}
function noticeFor(code){return Object.hasOwn(notices,code)?'Diagnostic code: '+code+' — '+notices[code]:'';}
// Only the two existing ranges can be read. No generic Google API proxy.
const MAX_SHEET_BYTES=8*1024*1024;
function requireAppRequest(req,env){
 const origin=req.headers.get('Origin'),site=req.headers.get('Sec-Fetch-Site');
 if(req.headers.get('X-HR-Request')!=='1'||(origin!==null&&origin!==env.HR_APP_ORIGIN)||(site!==null&&site!=='same-origin'))throw new Failure(403,'invalid_origin');
}
async function values(access,sheet,range,render,expectedFirst='Event ID'){
 const url='https://sheets.googleapis.com/v4/spreadsheets/'+sheet+'/values/'+encodeURIComponent(range)+'?'+new URLSearchParams({valueRenderOption:render,majorDimension:'ROWS'});
 const r=await fetchTimed(url,{headers:{Authorization:'Bearer '+access,Accept:'application/json'}});
 if(!r.ok)throw new Failure(r.status===401?401:[403,404].includes(r.status)?403:502,'sheet_read_failed');
 if(Number(r.headers.get('Content-Length')||0)>MAX_SHEET_BYTES)throw new Failure(413,'snapshot_too_large');
 if(!r.body)throw new Failure(502,'sheet_read_failed');
 const reader=r.body.getReader();let size=0;const chunks=[];
 try{while(true){const {done,value}=await reader.read();if(done)break;size+=value.byteLength;if(size>MAX_SHEET_BYTES){await reader.cancel();throw new Failure(413,'snapshot_too_large');}chunks.push(value);}}
 finally{reader.releaseLock();}
 const bytes=new Uint8Array(size);let at=0;for(const c of chunks){bytes.set(c,at);at+=c.byteLength;}
 let data;try{data=JSON.parse(dec.decode(bytes));}catch{throw new Failure(502,'sheet_read_failed');}
 if(!data||!Array.isArray(data.values)||!Array.isArray(data.values[0]))throw new Failure(502,'sheet_read_failed');
 // A mismatched header must not silently be interpreted as an empty ledger or source.
 const first=String(data.values[0][0]??'').trim();
 if(first!==expectedFirst)throw new Failure(502,'unexpected_sheet_header');
 return {values:data.values};
}
async function snapshot(req,env){
 requireAppRequest(req,env);
 const current=await session(req,env,true);if(!current)throw new Failure(401,'not_connected');
 const applications=await values(current.access,sheets(env)[0],"'Form Responses 1'!A:EB",'FORMATTED_VALUE','Timestamp');
 const journal=await values(current.access,sheets(env)[1],"'App Journal'!A:H",'UNFORMATTED_VALUE');
 // Recheck existence: a logout during the fetch must not release a snapshot.
 const sid=cookie(req,SESSION);const row=await env.SESSIONS.prepare('SELECT sealed, expires FROM sessions WHERE id=?').bind(await hash(sid)).first();
 if(!row||row.expires<=now())throw new Failure(401,'not_connected');
 return json({user:current.user,applications,journal});
}
// Append-only journal protocol shared with Windows. A successful HTTP append is
// not itself a confirmed revision: the ordered ledger must accept the event.
const JOURNAL_HEADER=['Event ID','Applicant ID','Parent revision','Part index','Part count','Payload JSON','Recorded UTC','Schema'];
const uuidPattern=/^[a-f0-9-]{36}$/;
const text=v=>v==null?'':String(v);
const object=v=>v!==null&&typeof v==='object'&&!Array.isArray(v);
const archived=p=>!!text(p?.archivedAt),purged=p=>!!text(p?.purgedAt),trashed=p=>!purged(p)&&!!text(p?.deletedAt);
const deadline=p=>Date.parse(text(p?.deletedAt))+30*86400000;
function lifecycle(prior,next){
 if(purged(prior))return false;
 if(purged(next))return !!prior&&trashed(prior)&&text(next.deletedAt)===text(prior.deletedAt)&&['purge','expire'].includes(next.trashAction);
 if(trashed(prior))return !trashed(next)&&archived(next)&&next.trashAction==='restore';
 if(trashed(next))return !!prior&&archived(prior)&&archived(next)&&next.trashAction==='delete'&&Number.isFinite(deadline(next));
 return true;
}
function ledgerOf(rows){
 const bad=()=>{throw new Failure(502,'invalid_journal');};
 if(!Array.isArray(rows)||JSON.stringify(rows[0]?.slice(0,8))!==JSON.stringify(JOURNAL_HEADER))bad();
 const groups=new Map(),records=new Map(),revisions=new Map(),accepted=new Set();
 for(const row of rows.slice(1)){
  if(!Array.isArray(row))bad();if(row.every(v=>v==null||v===''))continue;
  const [id,app,parent0,index,count,payload,,schema]=row,parent=text(parent0);
  if(row.length<8||typeof id!=='string'||!id||typeof app!=='string'||!app||!Number.isInteger(index)||!Number.isInteger(count)||count<1||count>300||index<0||index>=count||typeof payload!=='string'||schema!==1)bad();
  if(!groups.has(id))groups.set(id,{app,parent,count,parts:new Map()});
  const g=groups.get(id);if(g.app!==app||g.parent!==parent||g.count!==count||(g.parts.has(index)&&g.parts.get(index)!==payload))bad();g.parts.set(index,payload);
 }
 for(const [id,g] of groups){
  if(g.parts.size!==g.count)bad();g.raw=Array.from({length:g.count},(_,i)=>g.parts.get(i)).join('');let p;try{p=JSON.parse(g.raw);}catch{bad();}
  if(!object(p)||p.id!==g.app||typeof p.en!=='string')bad();
  if((revisions.get(g.app)||'')!==g.parent||!lifecycle(records.get(g.app),p))continue;
  records.set(g.app,p);revisions.set(g.app,id);accepted.add(id);
 }
 return {groups,records,revisions,accepted};
}
async function boundedBytes(body,limit){
 if(!body)throw new Failure(400,'missing_body');const reader=body.getReader();let size=0;const chunks=[];
 try{while(true){const {done,value}=await reader.read();if(done)break;size+=value.byteLength;if(size>limit){await reader.cancel();throw new Failure(413,'payload_too_large');}chunks.push(value);}}finally{reader.releaseLock();}
 const out=new Uint8Array(size);let at=0;for(const c of chunks){out.set(c,at);at+=c.byteLength;}return out;
}
async function activeSession(req,env){
 const sid=cookie(req,SESSION);if(!valid(sid))throw new Failure(401,'not_connected');
 const row=await env.SESSIONS.prepare('SELECT sealed, expires FROM sessions WHERE id=?').bind(await hash(sid)).first();
 if(!row||row.expires<=now())throw new Failure(401,'not_connected');
}
async function appJournal(req,env){
 requireAppRequest(req,env);const current=await session(req,env,true);if(!current)throw new Failure(401,'not_connected');
 const data=await values(current.access,sheets(env)[1],"'App Journal'!A:H",'UNFORMATTED_VALUE');await activeSession(req,env);return json(data);
}
async function appendJournal(req,env){
 requireAppRequest(req,env);if(req.headers.get('Origin')!==env.HR_APP_ORIGIN)throw new Failure(403,'invalid_origin');
 const current=await session(req,env,true);if(!current)throw new Failure(401,'not_connected');
 if(!/^application\/json(?:;|$)/i.test(req.headers.get('Content-Type')||''))throw new Failure(415,'invalid_content_type');
 if(Number(req.headers.get('Content-Length')||0)>8*1024*1024)throw new Failure(413,'payload_too_large');
 let e;try{e=JSON.parse(dec.decode(await boundedBytes(req.body,8*1024*1024)));}catch(err){if(err instanceof Failure)throw err;throw new Failure(400,'invalid_event');}
 const p=e?.record,a=p?.auditV1;
 if(!object(e)||typeof e.id!=='string'||!uuidPattern.test(e.id)||typeof e.applicant!=='string'||!e.applicant||e.applicant.length>200||typeof e.parent!=='string'||(e.parent!==''&&!uuidPattern.test(e.parent))||!object(p)||p.id!==e.applicant||typeof p.en!=='string'||(!purged(p)&&!p.en.trim())||!object(a)||a.eventId!==e.id||!Array.isArray(a.changes))throw new Failure(400,'invalid_event');
 if(a.actorId!==current.user.permissionId||a.actorEmail!==current.user.emailAddress||a.actorName!==current.user.displayName)throw new Failure(409,'account_changed');
 if(p.cvAttachment!=null){const c=p.cvAttachment;if(!object(c)||typeof c.name!=='string'||typeof c.data!=='string'||c.data.length>6990508||!/^JVBERi[0-3]/.test(c.data)||c.data.length%4!==0||!/^[A-Za-z0-9+/]+={0,2}$/.test(c.data))throw new Failure(400,'invalid_attachment');}
 const raw=JSON.stringify(p);if(raw.length>7500000)throw new Failure(413,'record_too_large');
 const {values:rows}=await values(current.access,sheets(env)[1],"'App Journal'!A:H",'UNFORMATTED_VALUE');const l=ledgerOf(rows);
 const existing=l.groups.get(e.id);if(existing){if(existing.app!==e.applicant||existing.parent!==e.parent||existing.raw!==raw)throw new Failure(409,'event_id_reused');return json({appended:false,conflict:!l.accepted.has(e.id),alreadyRecorded:true});}
 const prior=l.records.get(e.applicant);
 if((l.revisions.get(e.applicant)||'')!==e.parent||!lifecycle(prior,p))return json({appended:false,conflict:true});
 if(!prior&&!/^(M-[a-f0-9-]{36}|G2-[a-f0-9]{24})$/.test(e.applicant))throw new Failure(400,'invalid_new_applicant');
 if(p.trashAction==='restore'&&Date.now()>=deadline(prior))return json({appended:false,conflict:true});
 if(p.trashAction==='expire'&&(!Number.isFinite(deadline(prior))||Date.now()<deadline(prior)))return json({appended:false,conflict:true});
 const parts=[];let buf='';for(const ch of raw){buf+=ch;if(buf.length>=30000){parts.push(buf);buf='';}}if(buf)parts.push(buf);
 const at=new Date().toISOString(),newRows=parts.map((part,i)=>[e.id,e.applicant,e.parent,i,parts.length,part,at,1]);
 // Keep the existing bounded snapshot readable. Windows has its own limit and
 // may still require a future paginated journal migration as the ledger grows.
 if(enc.encode(JSON.stringify({values:[...rows,...newRows]})).byteLength>MAX_SHEET_BYTES-65536)throw new Failure(413,'journal_capacity');
 await activeSession(req,env);
 const url='https://sheets.googleapis.com/v4/spreadsheets/'+sheets(env)[1]+'/values/'+encodeURIComponent("'App Journal'!A:H")+':append?valueInputOption=RAW&insertDataOption=INSERT_ROWS';
 const r=await fetchTimed(url,{method:'POST',headers:{Authorization:'Bearer '+current.access,'Content-Type':'application/json',Accept:'application/json'},body:JSON.stringify({majorDimension:'ROWS',values:newRows})});
 if(!r.ok)throw new Failure(r.status===401?401:r.status===403?403:502,'journal_write_failed');
 // The client reads the ledger again and checks accepted/rejected; no overwrite.
 return json({appended:true,conflict:false});
}
function driveIds(value){
 const ids=[];for(const m of text(value).matchAll(/https:\/\/[^\s,;<>]+/g)){try{const u=new URL(m[0]);if(!['drive.google.com','docs.google.com'].includes(u.hostname)||u.protocol!=='https:')continue;const id=u.searchParams.get('id')||u.pathname.match(/\/d\/([-\w]{10,200})(?:\/|$)/)?.[1];if(id&&/^[-\w]{10,200}$/.test(id))ids.push(id);}catch{}}
 return ids;
}
const cvHeader=/CV Link|السيرة الذاتية|resume/i;
async function cvFile(req,env,id){
 requireAppRequest(req,env);if(!/^[-\w]{10,200}$/.test(id))throw new Failure(400,'invalid_file');
 const current=await session(req,env,true);if(!current)throw new Failure(401,'not_connected');
 const {values:rows}=await values(current.access,sheets(env)[1],"'App Journal'!A:H",'UNFORMATTED_VALUE');const ledger=ledgerOf(rows);
 let allowed=false;for(const p of ledger.records.values()){if(purged(p)||trashed(p))continue;const links=Array.isArray(p.cvLinks)?p.cvLinks:[];const answers=Array.isArray(p.answers)?p.answers:[];if(links.some(v=>driveIds(v).includes(id))||answers.some(a=>Array.isArray(a)&&cvHeader.test(text(a[0]))&&driveIds(a[1]).includes(id))){allowed=true;break;}}
 if(!allowed){const {values:source}=await values(current.access,sheets(env)[0],"'Form Responses 1'!A:EB",'FORMATTED_VALUE','Timestamp');const columns=source[0].map((v,i)=>cvHeader.test(text(v))?i:-1).filter(i=>i>=0);allowed=source.slice(1).some(row=>columns.some(i=>driveIds(row[i]).includes(id)));}
 if(!allowed)throw new Failure(404,'cv_not_linked');
 const base='https://www.googleapis.com/drive/v3/files/'+id;
 const meta=await googleGet(current.access,base+'?fields=name,mimeType,size,capabilities(canDownload)&supportsAllDrives=true','drive');
 if(meta?.capabilities?.canDownload===false)throw new Failure(403,'download_disabled');
 const native=text(meta?.mimeType).startsWith('application/vnd.google-apps.');const limit=30*1024*1024;
 if(Number(meta?.size||0)>limit)throw new Failure(413,'cv_too_large');
 const r=await fetchTimed(native?base+'/export?mimeType=application%2Fpdf':base+'?alt=media&supportsAllDrives=true',{headers:{Authorization:'Bearer '+current.access}});
 if(!r.ok)throw new Failure(r.status===401?401:r.status===403?403:r.status===404?404:502,'cv_read_failed');
 if(Number(r.headers.get('Content-Length')||0)>limit)throw new Failure(413,'cv_too_large');
 if(!r.body)throw new Failure(502,'cv_read_failed');await activeSession(req,env);
 let received=0;const stream=r.body.pipeThrough(new TransformStream({transform(chunk,controller){received+=chunk.byteLength;if(received>limit){controller.error(new Error('CV exceeds limit'));return;}controller.enqueue(chunk);}}));
 const h=headers('application/octet-stream');h.set('X-HR-Filename',encodeURIComponent((native?'CV.pdf':text(meta.name)||'CV').slice(0,255)));h.set('X-HR-Mime',native?'application/pdf':text(meta.mimeType).replace(/[^a-zA-Z0-9.+/_-]/g,'')||'application/octet-stream');return new Response(stream,{headers:h});
}
async function appLogout(req,env){
 requireAppRequest(req,env);if(req.headers.get('Origin')!==env.HR_APP_ORIGIN)throw new Failure(403,'invalid_origin');
 const sid=cookie(req,SESSION);if(valid(sid))await remove(env,await hash(sid));
 return json({connected:false},200,[cookieHeader(SESSION,'',0),cookieHeader(ATTEMPT,'',0)]);
}
async function formsProxy(req,env,url,staff){
 requireAppRequest(req,env);
 if(!['GET','POST'].includes(req.method))throw new Failure(405,'method_not_allowed');
 const route=url.pathname.replace(/^\/api\/forms\/(?:staff|public)/,'');
 if(staff&&!['/forms','/inbox'].includes(route)&&!/^\/forms\/[0-9a-f-]{36}(?:\/copy|\/publish)?$/.test(route)&&!/^\/submissions\/[0-9a-f-]{36}\/converted$/.test(route))throw new Failure(404,'not_found');
 if(!staff&&!['/forms',''].includes(route)&&!/^\/forms\/[0-9a-f-]{36}(?:\/versions\/[0-9a-f-]{36}\/submit)?$/.test(route))throw new Failure(404,'not_found');
 let current=null;if(staff){current=await session(req,env,true);if(!current)throw new Failure(401,'not_connected');}
 let payload='',parsed;
 if(req.method==='POST'){
  if(!/^application\/json(?:;|$)/i.test(req.headers.get('Content-Type')||''))throw new Failure(415,'invalid_content_type');
  if(Number(req.headers.get('Content-Length')||0)>15*1024*1024)throw new Failure(413,'payload_too_large');
  try{parsed=JSON.parse(dec.decode(await boundedBytes(req.body,15*1024*1024)));payload=JSON.stringify(parsed);}catch(e){if(e instanceof Failure)throw e;throw new Failure(400,'invalid_json');}
 }
 let upstream;try{upstream=new URL(env.HR_FORMS_ORIGIN);if(upstream.protocol!=='https:'||upstream.username||upstream.password||upstream.search||upstream.hash)throw new Error();}catch{throw new Failure(503,'forms_backend_not_configured');}
 upstream.pathname=`/api/${staff?'staff':'public'}${route}`;upstream.search=url.search;
 const headers={Accept:'application/json'};if(req.method==='POST')headers['Content-Type']='application/json';
 if(staff){if(!env.HR_FORMS_HMAC_SECRET||env.HR_FORMS_HMAC_SECRET.length<32)throw new Failure(503,'forms_backend_not_configured');const timestamp=String(now()),principal=current.user.emailAddress;if(typeof principal!=='string'||principal.length>180)throw new Failure(403,'invalid_identity');const canonical=`${timestamp}\n${req.method}\n${upstream.pathname}\n${principal}\n${payload}`,key=await crypto.subtle.importKey('raw',enc.encode(env.HR_FORMS_HMAC_SECRET),{name:'HMAC',hash:'SHA-256'},false,['sign']),signature=new Uint8Array(await crypto.subtle.sign('HMAC',key,enc.encode(canonical)));headers['X-HR-Timestamp']=timestamp;headers['X-HR-Principal']=principal;headers['X-HR-Signature']=Array.from(signature,b=>b.toString(16).padStart(2,'0')).join('');}
 let response;try{response=await fetch(upstream,{method:req.method,headers,...(req.method==='POST'?{body:payload}:{}),redirect:'error',signal:AbortSignal.timeout(30_000)});}catch{throw new Failure(503,'forms_backend_unavailable');}
 const bytes=new Uint8Array(await response.arrayBuffer());if(bytes.byteLength>2*1024*1024)throw new Failure(502,'forms_response_too_large');
 if(staff)await activeSession(req,env);
 const h=headersForForms();return new Response(bytes,{status:response.status,headers:h});
}
function headersForForms(){return {'Cache-Control':'no-store, private','Content-Type':'application/json; charset=utf-8','X-Content-Type-Options':'nosniff','Referrer-Policy':'no-referrer','X-Frame-Options':'DENY','Content-Security-Policy':"default-src 'none'; frame-ancestors 'none'; base-uri 'none'"};}
async function publicAsset(req,env){
 const asset=await env.ASSETS.fetch(req);const h=new Headers(asset.headers);
 h.set('X-Content-Type-Options','nosniff');h.set('X-Frame-Options','DENY');h.set('X-Robots-Tag','noindex, nofollow');h.set('Referrer-Policy','same-origin');
 if((h.get('Content-Type')||'').startsWith('text/html')){
   h.set('Cache-Control','no-store');
   h.set('Content-Security-Policy',"default-src 'self'; script-src 'self' 'wasm-unsafe-eval'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; font-src 'self' data:; connect-src 'self'; worker-src 'self' blob:; frame-ancestors 'none'; base-uri 'self'; form-action 'self'");
 }
 return new Response(asset.body,{status:asset.status,headers:h});
}
export default {async fetch(req,env){try{const u=new URL(req.url);if(u.origin!==env.HR_APP_ORIGIN)return reply('Not found',404);config(env);
 if(u.pathname==='/auth/login'&&req.method==='POST')return await begin(req,env);
 if(u.pathname==='/auth/callback'&&req.method==='GET')return await finish(req,env,u);
 if(u.pathname==='/auth/logout'&&req.method==='POST')return await signout(req,env);
 if(u.pathname==='/auth/session'&&req.method==='GET'){const s=await session(req,env);return json(s?{connected:true,...s}:{connected:false});}
 if(u.pathname==='/api/snapshot'&&req.method==='GET')return await snapshot(req,env);
 if(u.pathname==='/api/journal'&&req.method==='GET')return await appJournal(req,env);
 if(u.pathname==='/api/journal/append'&&req.method==='POST')return await appendJournal(req,env);
 if(u.pathname.startsWith('/api/forms/staff/'))return await formsProxy(req,env,u,true);
 if(u.pathname.startsWith('/api/forms/public/'))return await formsProxy(req,env,u,false);
 if(u.pathname.startsWith('/api/cv/')&&req.method==='GET')return await cvFile(req,env,u.pathname.slice('/api/cv/'.length));
 if(u.pathname==='/api/logout'&&req.method==='POST')return await appLogout(req,env);
 if(u.pathname.startsWith('/api/')||(!['/auth/check'].includes(u.pathname)&&u.pathname.startsWith('/auth/')))return reply('Not found',404);
 if(u.pathname==='/'&&req.method==='GET'&&env.ASSETS&&!u.searchParams.has('auth'))return await publicAsset(req,env);
 if((u.pathname==='/'||u.pathname==='/auth/check')&&req.method==='GET'){let s;try{s=await session(req,env);}catch(e){if(e instanceof Failure&&(e.status===401||e.status===403))return page(null,'Session no longer authorized. Reconnect.',env.HR_COMPANY_NAME);throw e;}return page(s?.user,noticeFor(u.searchParams.get('auth')),env.HR_COMPANY_NAME);}
 if(env.ASSETS&&['GET','HEAD'].includes(req.method))return await publicAsset(req,env);
 return reply('Not found',404);
 }catch(e){const status=e instanceof Failure?e.status:503;return json({error:e instanceof Failure?e.code:'temporarily_unavailable'},status);}}};
