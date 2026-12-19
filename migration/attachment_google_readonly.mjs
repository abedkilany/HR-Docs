// Explicit owner-side READ ONLY adapter, not a Drive destination or upload API.
import {Readable} from 'node:stream';
export function googleReadOnly(token,request=fetch){
 if(typeof token!=='string'||!token.trim())throw Error('READONLY_TOKEN_REQUIRED');
 async function get(id,media){if(typeof id!=='string'||!/^[A-Za-z0-9_-]{1,256}$/.test(id))throw Error('INVALID_FILE_ID');const u=new URL('https://www.googleapis.com/drive/v3/files/'+id);u.searchParams.set('supportsAllDrives','true');if(media)u.searchParams.set('alt','media');else u.searchParams.set('fields','id,size,mimeType,capabilities(canDownload),version,md5Checksum,trashed');const r=await request(u,{method:'GET',headers:{Authorization:'Bearer '+token},redirect:'error',signal:AbortSignal.timeout(media?180000:30000)});if(!r.ok)throw Error('GOOGLE_READ_FAILED_'+r.status);return r;}
 return {async metadata(id){const f=await (await get(id,false)).json();return {id:f.id,size:f.size,version:f.version,mime_type:f.mimeType,md5:f.md5Checksum,can_download:f.capabilities?.canDownload===true,trashed:f.trashed};},async read(id){const r=await get(id,true);if(!r.body)throw Error('MISSING_MEDIA_BODY');return Readable.fromWeb(r.body);}};
}
