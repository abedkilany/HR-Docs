// P07_10: offline file inventory from two independent source captures. No writes to Drive or D1.
import {compareCaptures,digest} from './source_snapshot.mjs';
export const MAX_RUNTIME_BYTES=10*1024*1024;
export const MAX_ARCHIVE_BYTES=256*1024*1024; // local rehearsal guard; larger files require a reviewed alternative
const supported=new Set(['application/pdf','image/jpeg','image/png']);
const validId=x=>typeof x==='string'&&/^[A-Za-z0-9_-]{1,256}$/.test(x);
const safeSize=x=>typeof x==='number'&&Number.isSafeInteger(x)&&x>=0?x:typeof x==='string'&&/^\d+$/.test(x)&&Number.isSafeInteger(Number(x))?Number(x):null;
export function attachmentPlan(first,second){
 const p=compareCaptures(first,second),meta=new Map(p.original.files.map(f=>[f.id,f])),refs=new Map();
 for(const r of p.attachmentInventory.refs){if(!validId(r.id))throw Error('INVALID_FILE_ID');if(!refs.has(r.id))refs.set(r.id,[]);refs.get(r.id).push(r.location);}
 const entries=[...new Set([...meta.keys(),...refs.keys()])].sort().map(id=>{
  if(!validId(id))throw Error('INVALID_FILE_ID');const f=meta.get(id),locations=refs.get(id)??[],issues=[];const size=safeSize(f?.size);
  if(!f)issues.push('MISSING_METADATA');else{
   if(size===null)issues.push('UNKNOWN_SIZE');else if(size>MAX_ARCHIVE_BYTES)issues.push('ARCHIVE_LIMIT');
   if(f.can_download!==true)issues.push('DOWNLOAD_NOT_AUTHORIZED');
   if(typeof f.version!=='string'||!/^\d+$/.test(f.version))issues.push('MISSING_VERSION');
   if(typeof f.md5!=='string'||!/^[0-9a-f]{32}$/i.test(f.md5))issues.push('MISSING_SOURCE_CHECKSUM');
   if(typeof f.mime_type!=='string'||f.mime_type.startsWith('application/vnd.google-apps.'))issues.push('NATIVE_OR_UNKNOWN_TYPE');
  }
  const review=[];if(!locations.length)review.push('UNREFERENCED_FILE');if(!supported.has(f?.mime_type))review.push('UNSUPPORTED_RUNTIME_FORMAT');if(size===0)review.push('EMPTY_FILE');if(size!==null&&size>MAX_RUNTIME_BYTES)review.push('RUNTIME_SIZE_LIMIT');
  return {id,key:digest(['p07-file-v1',id]),locations,metadata:f?structuredClone(f):null,size,issues,review,disposition:issues.length?'blocked':review.length?'archive_only':'runtime_candidate'};
 });
 const bytes=entries.reduce((n,e)=>n+(e.size??0),0);if(!Number.isSafeInteger(bytes*2))throw Error('CAPACITY_OVERFLOW');
 const body={version:1,mode:'LOCAL_ATTACHMENT_REHEARSAL_ONLY',liveGate:'BLOCKED_NO_IMPORT',sourceSha256:p.sourceSha256,entries,unparsed:p.attachmentInventory.unparsed,summary:{uniqueFiles:entries.length,referenced:entries.filter(e=>e.locations.length).length,referenceOccurrences:p.attachmentInventory.refs.length,unreferenced:entries.filter(e=>!e.locations.length).length,blocked:entries.filter(e=>e.disposition==='blocked').length,archiveOnly:entries.filter(e=>e.disposition==='archive_only').length,runtimeCandidates:entries.filter(e=>e.disposition==='runtime_candidate').length,unparsed:p.attachmentInventory.unparsed.length,knownBytes:bytes,twoCopyKnownBytes:bytes*2,unknownSizes:entries.filter(e=>e.size===null).length}};
 return {...body,planSha256:digest(body)};
}
