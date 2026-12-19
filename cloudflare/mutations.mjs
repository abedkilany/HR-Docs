// Narrow JSON transport over existing P05 authenticated transactional handlers.
const origin='https://ali-baba-hr-v050-dev.alibabasupermarket13.workers.dev';
const id=v=>typeof v==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/i.test(v);
const reply=(body,status=200)=>Response.json(body,{status,headers:{'Cache-Control':'no-store','X-Content-Type-Options':'nosniff','Referrer-Policy':'no-referrer'}});
const fail=(error,status)=>reply({status:'FAIL',error},status);
export async function mutationApi(req,env,backend,ctx){
 if(req.method!=='POST')return fail('METHOD_NOT_ALLOWED',405);
 if(req.headers.get('Origin')!==origin)return fail('INVALID_REQUEST_ORIGIN',403);
 const u=new URL(req.url);let target,expected;
 if(u.pathname==='/api/v1/application/create'){
  // Force manual applications only; never expose the owner catalog through this adapter.
  if(u.search)return fail('INVALID_INPUT',400);
  const ct=req.headers.get('Content-Type')||'';
  if(!ct.startsWith('application/x-www-form-urlencoded'))return fail('INVALID_FORM',415);
  // Bound input even if Content-Length is absent.
  const reader=req.body?.getReader();if(!reader)return fail('INVALID_FORM',400);
  const chunks=[];let n=0;try{for(;;){const {done,value}=await reader.read();if(done)break;n+=value.length;if(n>2048){await reader.cancel();return fail('INPUT_TOO_LARGE',413);}chunks.push(value);}}finally{reader.releaseLock();}
  const bytes=new Uint8Array(n);let offset=0;for(const part of chunks){bytes.set(part,offset);offset+=part.length;}
  const f=new URLSearchParams(new TextDecoder().decode(bytes));
  const keys=['request_key','job_id','full_name','phone','email'];
  if([...f.keys()].some(k=>!keys.includes(k))||keys.some(k=>f.getAll(k).length!==1)||!id(f.get('job_id'))||!id(f.get('request_key')))return fail('INVALID_INPUT',400);
  f.set('kind','application');const h=new Headers(req.headers);h.delete('Content-Length');h.set('Content-Type','application/x-www-form-urlencoded');
  target=new Request(origin+'/staff/recruitment/create',{method:'POST',headers:h,body:f.toString()});expected='/staff/recruitment';
 }else{
  const aid=u.searchParams.get('id'),replace=u.searchParams.get('replace');
  const upload=u.pathname==='/api/v1/attachment/upload';
  if(!upload&&u.pathname!=='/api/v1/attachment/remove')return fail('NOT_FOUND',404);
  if(!id(aid)||u.searchParams.getAll('id').length!==1||u.searchParams.getAll('replace').length>1||[...u.searchParams.keys()].some(k=>k!=='id'&&!(upload&&k==='replace'))||(replace!==null&&!id(replace)))return fail('INVALID_INPUT',400);
  const path='/staff/attachments/'+(upload?'upload':'remove');
  const query=new URLSearchParams({id:aid});if(replace!==null)query.set('replace',replace);
  target=new Request(origin+path+'?'+query,req);expected='/staff/attachments?id='+aid;
 }
 try{
  const r=await backend.fetch(target,env,ctx);
  if(r.status===303&&r.headers.get('Location')===expected)return reply({status:'PASS'});
  const errors={400:'INVALID_INPUT',401:'SIGN_IN_REQUIRED',403:'FORBIDDEN',404:'NOT_FOUND',409:'CONFLICT_RELOAD',413:'INPUT_TOO_LARGE',415:'INVALID_FILE_OR_FORM',429:'RATE_LIMITED'};
  return fail(errors[r.status]||'UNCONFIRMED_WRITE',r.status>=400&&r.status<=599?r.status:502);
 }catch{return fail('UNCONFIRMED_WRITE',503);}
}
