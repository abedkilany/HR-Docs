// Explicit transport allowlist. All authorization, validation and writes remain in P05 handlers.
const origin='https://ali-baba-hr-v050-dev.alibabasupermarket13.workers.dev';
const getRoutes={accounts:'/staff/accounts',forms:'/staff/forms','form-detail':'/staff/forms/edit','form-version':'/staff/forms/version',inbox:'/staff/portal/inbox',receipt:'/staff/portal/receipt',cv:'/staff/portal/cv',source:'/staff/portal/application-source'};
const postRoutes={'catalog-create':['/staff/recruitment/create','/staff/recruitment'],'catalog-change':['/staff/operations/catalog/change','/staff/operations/catalog'],'account-invite':['/staff/accounts/invite','/staff/accounts'],'account-access':['/staff/accounts/access','/staff/accounts'],'form-create':['/staff/forms/create','/staff/forms/edit?id='],'form-change':['/staff/forms/change','/staff/forms/edit?id='],'portal-convert':['/staff/portal/convert','/staff/recruitment/lifecycle/application?id=']};
export const adminGet=Object.keys(getRoutes).map(k=>'/api/v1/admin/'+k);
export const adminPost=Object.keys(postRoutes).map(k=>'/api/v1/admin/'+k);
const uuid=/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/i;
const reply=(body,status=200)=>Response.json(body,{status,headers:{'Cache-Control':'no-store','X-Content-Type-Options':'nosniff','Referrer-Policy':'no-referrer'}});
const fail=(error,status)=>reply({status:'FAIL',error},status);
export async function adminApi(req,env,backend,ctx){
 const u=new URL(req.url),key=u.pathname.split('/').at(-1),read=Object.hasOwn(getRoutes,key),write=Object.hasOwn(postRoutes,key);
 if(![...adminGet,...adminPost].includes(u.pathname)||!read&&!write)return fail('NOT_FOUND',404);
 if(req.method!==(read?'GET':'POST'))return fail('METHOD_NOT_ALLOWED',405);
 if(write&&req.headers.get('Origin')!==origin)return fail('INVALID_REQUEST_ORIGIN',403);
 const queryKeys=key==='form-version'?['id','version','lang']:['form-detail','receipt','source','cv'].includes(key)?['id']:[];
 if([...u.searchParams.keys()].some(k=>!queryKeys.includes(k))||queryKeys.some(k=>u.searchParams.getAll(k).length!==1||(k==='lang'?!['ar','en'].includes(u.searchParams.get(k)):!uuid.test(u.searchParams.get(k)))))return fail('INVALID_INPUT',400);
 const h=new Headers(req.headers);h.set('Accept','application/json');h.delete('Content-Length');let body,fields;
 if(write){
  if(!(h.get('Content-Type')||'').startsWith('application/x-www-form-urlencoded'))return fail('INVALID_FORM',415);
  const reader=req.body?.getReader();if(!reader)return fail('INVALID_FORM',400);
  let n=0;const chunks=[];try{for(;;){const {done,value}=await reader.read();if(done)break;n+=value.length;if(n>32768){await reader.cancel();return fail('INPUT_TOO_LARGE',413);}chunks.push(value);}}finally{reader.releaseLock();}
  const bytes=new Uint8Array(n);let offset=0;for(const c of chunks){bytes.set(c,offset);offset+=c.length;}body=new TextDecoder().decode(bytes);fields=new URLSearchParams(body);
  if([...fields.keys()].some(k=>fields.getAll(k).length!==1))return fail('INVALID_INPUT',400);
  if(key==='catalog-create'&&!['department','job'].includes(fields.get('kind')))return fail('INVALID_INPUT',400);
 }
 try{
  const path=read?getRoutes[key]:postRoutes[key][0];const r=await backend.fetch(new Request(origin+path+u.search,{method:req.method,headers:h,body}),env,ctx);
  if(key==='cv'&&r.status===200){const mime=r.headers.get('Content-Type'),length=r.headers.get('Content-Length');if(!['application/pdf','image/jpeg','image/png'].includes(mime)||!length||!/^\d+$/.test(length)||Number(length)<1||Number(length)>10*1024*1024){await r.body?.cancel();return fail('INVALID_ATTACHMENT',502);}return new Response(r.body,{headers:{'Content-Type':mime,'Content-Length':length,'Cache-Control':'no-store','X-Content-Type-Options':'nosniff','Content-Security-Policy':"sandbox; default-src 'none'; frame-ancestors 'none'",'Referrer-Policy':'no-referrer'}});}
  if(read&&key!=='cv'&&r.status===200&&(r.headers.get('Content-Type')||'').includes('application/json')){const value=await r.json();if(value.status==='PASS')return reply(value);}
  if(write&&r.status===303){const loc=r.headers.get('Location')||'',expected=postRoutes[key][1];if(!expected.endsWith('=')&&loc===expected)return reply({status:'PASS'});if(expected.endsWith('=')&&loc.startsWith(expected)&&uuid.test(loc.slice(expected.length))&&(key!=='form-change'||loc.slice(expected.length)===fields.get('id')))return reply({status:'PASS',id:loc.slice(expected.length)});}
  const errors={400:'INVALID_INPUT',401:'SIGN_IN_REQUIRED',403:'FORBIDDEN',404:'NOT_FOUND',409:'CONFLICT_RELOAD',413:'INPUT_TOO_LARGE',415:'INVALID_FORM'};
  return fail(errors[r.status]||'UNCONFIRMED_RESULT',r.status>=400&&r.status<=599?r.status:502);
 }catch{return fail('UNCONFIRMED_RESULT',503);}
}
