// P07_08: validated local review, no writes to source or target.
import {digest} from './source_snapshot.mjs';
import {validateDecisions} from './review.mjs';
import {mappingTemplate,proposeMappings} from './field_mapping.mjs';
export function reviewSession(prepared,probe,expected,resume){
 if(prepared?.mode!=='PRIVATE_SOURCE_PREPARATION'||prepared.gate!=='BLOCKED_NO_IMPORT'||prepared.sourceSha256!==digest(prepared.original)||prepared.review?.manifestSha256!==digest(prepared.review?.manifest))throw Error('INVALID_PREPARED_SOURCE');
 const manifest=prepared.review.manifest, template=mappingTemplate(prepared,probe,expected);
 const records=new Map(manifest.records.map(r=>[r.id,r]));
 const excel=manifest.items.filter(i=>i.detail.type==='excel_review').map(i=>({reviewId:i.reviewId,row:i.detail.row,raw:i.detail.raw,candidates:i.detail.candidates.map(c=>{const r=records.get(c.recordId);if(!r||r.deleted)throw Error('INVALID_CANDIDATE');return {...c,sourceKey:r.sourceKey,state:r.state,raw:r.raw,latest:r.chain?.latest??null};})}));
 const others=manifest.items.filter(i=>i.detail.type!=='excel_review');
 const counts=Object.fromEntries(template.entries.map(e=>[e.key,0]));
 for(const r of manifest.records.filter(r=>!r.deleted)){const p=r.chain?.latest;const department=String(p?.dep??p?.sourceDepartment??r.raw?.answers?.[1]?.value??'').trim();const k=digest([r.sourceKey.split(':')[0],department]);counts[k]++;}
 const jobs=template.catalog.jobs.filter(j=>j.enabled===1&&template.catalog.departments.some(d=>d.id===j.department_id&&d.enabled===1)).map(j=>({...j,department:template.catalog.departments.find(d=>d.id===j.department_id)}));
 function validate(input){
  if(!input||!Array.isArray(input.excel)||!Array.isArray(input.mapping))throw Error('INVALID_INPUT');
  const d={version:1,manifestSha256:input.manifestSha256,entries:input.excel.map(x=>({reviewId:x.reviewId,decision:x.decision,candidateId:x.candidateId,note:x.note}))};
  const m={version:1,sourceSha256:input.sourceSha256,catalogSha256:input.catalogSha256,entries:input.mapping.map(x=>{if(typeof x.reason!=='string'||x.reason.length>2000||!(x.jobId===null||typeof x.jobId==='string'))throw Error('INVALID_MAPPING_DECISION');return {key:x.key,jobId:x.jobId,reason:x.reason};})};
  const review=validateDecisions(manifest,d),proposal=proposeMappings(prepared,probe,expected,m);
  return {d,m,summary:{gate:'BLOCKED_NO_IMPORT',ownerApprovalVerified:false,excel:review.counts,unresolvedExcel:review.unresolved,unmappedGroups:m.entries.filter(x=>x.jobId===null).length,otherReviewItems:others.length,mapping:proposal.summary}};
 }
 const initial=resume??{manifestSha256:prepared.review.manifestSha256,sourceSha256:template.sourceSha256,catalogSha256:template.catalogSha256,excel:prepared.review.decisions.entries,mapping:template.entries.map(({key,jobId,reason})=>({key,jobId,reason}))};
 validate(initial);
 return {validate,data:{initial,excel,groups:template.entries.map(e=>({...e,count:counts[e.key]})),jobs,otherCounts:Object.fromEntries([...new Set(others.map(i=>i.detail.type))].map(t=>[t,others.filter(i=>i.detail.type===t).length]))}};
}
