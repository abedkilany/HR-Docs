// Read-only attachment metadata. Content uses the existing authenticated checksum-verifying P05 routes.
const origin='https://ali-baba-hr-v050-dev.alibabasupermarket13.workers.dev';
const id=v=>typeof v==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/i.test(v);
const reply=(body,status=200)=>new Response(JSON.stringify(body),{status,headers:{'Content-Type':'application/json; charset=utf-8','Cache-Control':'no-store','X-Content-Type-Options':'nosniff','Referrer-Policy':'no-referrer'}});
export async function attachmentApi(req,env,backend,ctx){
 if(req.method!=='GET')return reply({status:'FAIL'},405);
 const u=new URL(req.url),aid=u.searchParams.get('id');
 const forward=(path,query)=>backend.fetch(new Request(new URL(path+'?'+new URLSearchParams(query),origin),{headers:req.headers}),env,ctx);
 // Authenticate before any attachment metadata is queried; validate the application using P05.
 const me=await forward('/api/v1/me',{});if(me.status!==200)return me;
 if(!id(aid))return reply({status:'FAIL'},400);
 const a=await forward('/api/v1/application',{id:aid});if(a.status!==200)return a;
 try{
  const detail=await a.json();if(detail.status!=='PASS'||detail.application?.id!==aid)return reply({status:'FAIL'},502);
  if(u.pathname.endsWith('/content')){
   const kind=u.searchParams.get('kind'),file=u.searchParams.get('file');if(!id(file))return reply({status:'FAIL'},400);
   if(kind==='staff'){const content=await forward('/staff/attachments/content',{id:aid,file});if(content.status!==200)return content;const current=await forward('/api/v1/me',{});if(current.status!==200){await content.body?.cancel();return current;}return content;}
   if(kind==='portal'&&detail.application.portal_submission_id===file)return forward('/staff/portal/cv',{id:file});
   return reply({status:'FAIL'},404);
  }
  const rows=(await env.DB.prepare('SELECT id,filename,mime_type,size_bytes FROM hr_attachments WHERE application_id=? AND ready_at_ms IS NOT NULL AND retired_at_ms IS NULL ORDER BY created_at_ms DESC,id LIMIT 20').bind(aid).all()).results;
  const items=rows.map(r=>({...r,kind:'staff'}));
  if(id(detail.application.portal_submission_id)){
   const r=await env.DB.prepare("SELECT filename,mime_type,size_bytes FROM hr_portal_uploads WHERE submission_id=? AND state='committed'").bind(detail.application.portal_submission_id).first();
   if(r)items.push({...r,id:detail.application.portal_submission_id,kind:'portal'});
  }
  const current=await forward('/api/v1/me',{});if(current.status!==200)return current;
  return reply({status:'PASS',items});
 }catch{return reply({status:'FAIL',error:'ATTACHMENTS_UNAVAILABLE'},503);}
}
