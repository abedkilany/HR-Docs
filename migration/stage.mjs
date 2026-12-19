// Offline staging only. Never writes to Drive or D1.
import {plan,replay} from './dry_run.mjs';
import {createHash} from 'node:crypto';
const hash=x=>createHash('sha256').update(JSON.stringify(x)).digest('hex');
const str=x=>String(x??'');
const pad=(r,n)=>Array.from({length:n},(_,i)=>r?.[i]??'');
export function stage(a,b){
 const audit=plan(a,b), headers=a.headers[0], {chains}=replay(a.journalRows);
 const overlays=new Map(chains.filter(c=>c.latest.source==='form').map(c=>[Number(c.latest.sourceRef.split('!').at(-1)),c]));
 const ids=new Map(a.databaseRows.flatMap((r,i)=>a.databaseKeyRows[i]?.[0]?[[JSON.stringify(pad(r,headers.length)),a.databaseKeyRows[i][0]]]:[]));
 const records=[],exceptions=[],attachments=[];
 const add=(key,raw,chain)=>{const p=chain?.latest; const deleted=Boolean(p?.deletedAt); const state=p?.state??'new'; const id=hash(['legacy-v1',key]);
 records.push({id,sourceKey:key,deleted,state,raw,chain});
 if(!deleted&&!['new','review','hold','interview','approved','rejected'].includes(state))exceptions.push({type:'state',id,state});
 if(!deleted)exceptions.push({type:'job_mapping',id});
 return id;};
 const files=new Map(a.files.map(f=>[f.id,f]));
 for(let i=0;i<a.formRows.length;i++){const r=a.formRows[i];if(!r[0])continue;const key=ids.get(JSON.stringify(pad(r,headers.length)));const id=add('form:'+key,{row:i+2,answers:headers.map((header,j)=>({column:j+1,header,value:r[j]??''}))},overlays.get(i+2));
 const seen=new Set();for(let j=0;j<headers.length;j++){if(!/CV Link|السيرة الذاتية/i.test(headers[j]))continue;for(const m of str(r[j]).matchAll(/(?:[?&]id=|\/file\/d\/)([A-Za-z0-9_-]+)/g)){if(seen.has(m[1]))continue;seen.add(m[1]);const f=files.get(m[1]);const supported=['application/pdf','image/jpeg','image/png'].includes(f?.mime_type);const eligible=supported&&f?.can_download===true&&Number.isSafeInteger(Number(f.size))&&Number(f.size)>0&&Number(f.size)<=10485760;attachments.push({id:hash([id,m[1]]),recordId:id,driveId:m[1],metadata:f??null,policy:eligible?'verify_bytes_before_copy':'preserve_original_reference',contentVerified:false});if(!eligible)exceptions.push({type:'attachment',id,driveId:m[1]});}}}
 for(const c of chains.filter(c=>c.latest.source!=='form'))add('journal:'+c.id,null,c);
 for(let i=0;i<a.legacyRows.length;i++){const r=a.legacyRows[i];if(str(r[15]).startsWith('REVIEW'))exceptions.push({type:'excel_review',id:hash(['excel-review',i+2,r]),row:i+2,raw:r});}
 if(records.filter(r=>!r.deleted).length!==audit.activeProvisional||records.filter(r=>r.deleted).length!==audit.tombstones)throw Error('STAGE_COUNT_MISMATCH');
 return {mode:'OFFLINE_PRIVATE_STAGING',gate:'BLOCKED_NO_IMPORT',audit,records,attachments,exceptions,legacyRows:a.legacyRows,journalRows:a.journalRows};
}
