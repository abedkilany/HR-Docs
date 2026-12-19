// Pure planner. No live target approval, no remote writes. Always reconstruct from two captures.
import {compareCaptures,digest} from './source_snapshot.mjs';
import {reviewSession} from './review_ui_model.mjs';
import {proposeMappings,mappingTemplate} from './field_mapping.mjs';
import {inspect} from './target_check.mjs';
import {readFileSync} from 'node:fs';
const expected=JSON.parse(readFileSync(new URL('./target_contract.json',import.meta.url),'utf8'));
const infrastructure=new Set(['LEGACY_PROVENANCE_SCHEMA_REQUIRED','CREATED_UPDATED_TIMESTAMP_MAPPING_REQUIRED']);
const fail=x=>{throw Error(x)};
// Deterministic UUIDv8, namespaced by immutable source identity rather than mutable payload.
export function rehearsalId(kind,key){const h=digest(['ali-baba-hr-p07-v1',kind,key]);return `${h.slice(0,8)}-${h.slice(8,12)}-8${h.slice(13,16)}-${((parseInt(h[16],16)&3)|8).toString(16)}${h.slice(17,20)}-${h.slice(20,32)}`;}
export function planImport({first,second,probe,resume,timestamps}){
 const p=compareCaptures(first,second),target=inspect(probe,expected);
 if(target.schema_status!=='PASS')fail('TARGET_SCHEMA_BLOCKED');
 if(!resume)fail('REVIEW_PROPOSALS_REQUIRED');
 const {d,m,summary}=reviewSession(p,probe,expected,resume).validate(resume), mapping=proposeMappings(p,probe,expected,m);
 const catalog=mappingTemplate(p,probe,expected).catalog;
 if(timestamps?.version!==1||timestamps.manifestSha256!==p.review.manifestSha256||!Array.isArray(timestamps.entries))fail('TIMESTAMP_MANIFEST_MISMATCH');
 const time=new Map(), active=new Set(mapping.records.filter(r=>r.action!=='tombstone').map(r=>r.id));
 for(const t of timestamps.entries){if(!active.has(t.recordId)||time.has(t.recordId)||!Number.isSafeInteger(t.createdAtMs)||t.createdAtMs<=0||!Number.isSafeInteger(t.updatedAtMs)||t.updatedAtMs<t.createdAtMs||typeof t.reason!=='string'||!t.reason.trim()||t.reason.length>2000)fail('INVALID_TIMESTAMP_PROPOSAL');time.set(t.recordId,t);}
 const units=[],keys=new Set();
 const add=(kind,key,payload)=>{const unit_key=kind+':'+key;if(keys.has(unit_key))fail('DUPLICATE_IMPORT_UNIT');keys.add(unit_key);units.push({unit_key,kind,payload,payload_sha256:digest(payload)});};
 // Preserve every source row, including duplicates and blank positions, with capture metadata.
 for(const [name,s] of Object.entries(p.original.sheets)){
  const {values,unformatted,...meta}=s;add('source_meta',name,meta);
  for(const [kind,rows] of [['formatted',values],['unformatted',unformatted??[]]])rows.forEach((row,i)=>add('source_row',`${name}:${kind}:${i+1}`,row));
 }
 add('capture','revisions',p.original.revisions);
 for(const f of p.original.files)add('file_metadata',f.id,f);
 for(const [i,r] of p.attachmentInventory.refs.entries())add('attachment_reference',String(i),r);
 for(const [i,r] of p.attachmentInventory.unparsed.entries())add('unparsed_reference',String(i),r);
 for(const item of p.review.manifest.items)add('review_item',item.reviewId,item);
 for(const e of d.entries)add('excel_proposal',e.reviewId,e);
 for(const e of m.entries)add('job_proposal',e.key,e);
 const ids=new Set();
 for(const r of mapping.records){const source=r.provenance;
  const issues=r.issues.filter(x=>!infrastructure.has(x));const t=time.get(r.id);
  if(!source.deleted&&!t)issues.push('TIMESTAMP_REVIEW');
  if(!source.deleted&&p.review.manifest.items.some(i=>i.detail.id===r.id&&!['job_mapping','attachment'].includes(i.detail.type)))issues.push('SOURCE_REVIEW');
  // Existing Excel proposals are NOT executed: separate and link decisions require further mapping.
  if(!source.deleted&&d.entries.some(e=>e.decision==='propose_link'&&e.candidateId===r.id))issues.push('EXCEL_LINK_NOT_APPLIED');
  const disposition=source.deleted?'tombstone':issues.length?'blocked':'rehearsed';
  const applicationId=disposition==='rehearsed'?rehearsalId('application',source.sourceKey):null;
  if(applicationId&&ids.has(applicationId))fail('APPLICATION_ID_COLLISION');if(applicationId)ids.add(applicationId);
  add('record',source.sourceKey,{source,issues:[...new Set(issues)],proposal:r.proposal??null,timestamp:t??null,disposition,applicationId});
 }
 const counts={active:mapping.summary.active,tombstones:mapping.summary.tombstones,rehearsable:ids.size,blocked:mapping.summary.active-ids.size,excelProposals:d.entries.length,unresolvedExcel:summary.unresolvedExcel,attachmentReferences:p.attachmentInventory.refs.length};
 const body={version:1,mode:'LOCAL_REHEARSAL_ONLY',liveGate:'BLOCKED_NO_IMPORT',sourceSha256:p.sourceSha256,manifestSha256:p.review.manifestSha256,catalogSha256:target.catalog_sha256,targetCounts:target.counts,catalog,counts,units};
 return {...body,planSha256:digest(body)};
}
