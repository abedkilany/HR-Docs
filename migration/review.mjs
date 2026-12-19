// P07_05: offline, private review package. No network, DB, or import.
import {createHash} from 'node:crypto';
import {stage} from './stage.mjs';
const digest=x=>createHash('sha256').update(JSON.stringify(x)).digest('hex');
const str=x=>String(x??'');
const norm=x=>str(x).normalize('NFKC').trim().toLowerCase().replace(/\s+/g,' ');
const phone=x=>str(x).replace(/\D/g,'');
const fail=x=>{throw Error(x)};
function identity(r){const p=r.chain?.latest??{},v=r.raw?.answers??[];return {names:[p.ar,p.en,v[2]?.value].map(norm).filter(Boolean),phone:phone(p.phone??v[3]?.value),email:norm(p.email??v[4]?.value)};}
function candidates(row,records){const ph=phone(row[3]),name=norm(row[2]);if(!ph)return [];return records.filter(r=>!r.deleted).flatMap(r=>{const i=identity(r);return i.phone===ph?[{recordId:r.id,match:name&&i.names.includes(name)?'name_and_phone':'phone_only'}]:[];}).sort((a,b)=>a.recordId.localeCompare(b.recordId));}
export function prepareReview(a,b){
 const base=stage(a,b), records=base.records.map(r=>{
  const row=r.raw?.row; const rawSource=row?{formRow:a.formRows[row-2],dateSerialRow:a.dateSerialRows[row-2],databaseKeyRow:a.databaseKeyRows.find(k=>str(k[0])===r.sourceKey.slice(5))??null}:null;
  if(row&&!rawSource.databaseKeyRow)fail('PROVENANCE_KEY_MISSING');
  const source={sourceKey:r.sourceKey,raw:r.raw,rawSource,chain:r.chain??null};
  return {...r,rawSource,sourceSha256:digest(source),action:r.deleted?'tombstone':'blocked'};
 });
 const unique=new Set(records.map(r=>r.id));if(unique.size!==records.length)fail('DUPLICATE_STAGE_ID');
 const items=base.exceptions.map(e=>{
  const subject=records.find(r=>r.id===e.id);const detail={...e};
  if(e.type==='excel_review')detail.candidates=candidates(e.raw,records);
  return {reviewId:digest(['review-v1',detail,subject?.sourceSha256??null]),detail,decision:'pending'};
 });
 // P07_04 defaults nullish journal state to new; retain the missing-state exception explicitly.
 for(const r of records.filter(r=>!r.deleted&&r.chain&&(!Object.hasOwn(r.chain.latest,'state')||r.chain.latest.state==null))){const detail={type:'state_missing',id:r.id};items.push({reviewId:digest(['review-v1',detail,r.sourceSha256]),detail,decision:'pending'});}
 // Preserve possible cross-source contacts as review items, never deduplicate.
 const form=records.filter(r=>!r.deleted&&r.sourceKey.startsWith('form:'));
 for(const r of records.filter(r=>!r.deleted&&!r.sourceKey.startsWith('form:'))){const i=identity(r);const matches=form.flatMap(f=>{const j=identity(f);const via=[...(i.phone&&i.phone===j.phone?['phone']:[]),...(i.email&&i.email===j.email?['email']:[])];return via.length?[{recordId:f.id,via}]:[];});if(matches.length){const detail={type:'possible_contact_overlap',id:r.id,candidates:matches};items.push({reviewId:digest(['review-v1',detail,r.sourceSha256]),detail,decision:'pending'});}}
 if(items.filter(x=>x.detail.type==='excel_review').length!==base.audit.excelReview)fail('EXCEL_REVIEW_COUNT_MISMATCH');
 if(new Set(items.map(x=>x.reviewId)).size!==items.length)fail('DUPLICATE_REVIEW_ID');
 // Retain all source metadata and both raw provenance classes. The manifest is private PII.
 const manifest={version:1,mode:'OFFLINE_PRIVATE_REVIEW',gate:'BLOCKED_NO_IMPORT',snapshotSha256:base.audit.snapshotSha256,records,attachments:base.attachments,files:a.files,legacyRows:base.legacyRows,journalRows:base.journalRows,items};
 const manifestSha256=digest(manifest);
 const decisions={version:1,manifestSha256,entries:items.filter(x=>x.detail.type==='excel_review').map(x=>({reviewId:x.reviewId,decision:'pending',candidateId:null,note:''}))};
 return {manifest,manifestSha256,decisions,summary:{mode:manifest.mode,gate:manifest.gate,manifestSha256,active:base.audit.activeProvisional,tombstones:base.audit.tombstones,excelReview:base.audit.excelReview,attachmentReferences:base.attachments.length,uniqueFormFileLinks:base.audit.files.links,contentVerified:0,reviewCounts:Object.fromEntries([...new Set(items.map(x=>x.detail.type))].sort().map(k=>[k,items.filter(x=>x.detail.type===k).length]))}};
}
// Decisions are proposals only. No merging, creation, removal or status mapping occurs.
export function validateDecisions(manifest,decisions){
 if(manifest?.version!==1||manifest.mode!=='OFFLINE_PRIVATE_REVIEW'||manifest.gate!=='BLOCKED_NO_IMPORT'||decisions?.version!==1||decisions.manifestSha256!==digest(manifest)||!Array.isArray(decisions.entries))fail('STALE_OR_INVALID_MANIFEST');
 const expected=new Map(manifest.items.filter(x=>x.detail.type==='excel_review').map(x=>[x.reviewId,x]));
 const seen=new Set(),counts={pending:0,defer:0,propose_separate:0,propose_link:0};
 for(const d of decisions.entries){const item=expected.get(d.reviewId);if(!item||seen.has(d.reviewId))fail('UNKNOWN_OR_DUPLICATE_REVIEW');seen.add(d.reviewId);
  if(!Object.hasOwn(counts,d.decision)||typeof d.note!=='string'||d.note.length>2000)fail('INVALID_DECISION');
  if(d.decision!=='pending'&&!d.note.trim())fail('DECISION_REASON_REQUIRED');
  if(d.decision==='propose_link'){if(!item.detail.candidates.some(c=>c.recordId===d.candidateId)||!manifest.records.some(r=>r.id===d.candidateId&&!r.deleted))fail('INVALID_LINK_CANDIDATE');}
  else if(d.candidateId!==null)fail('UNEXPECTED_LINK_CANDIDATE');
  counts[d.decision]++;
 }
 if(seen.size!==expected.size)fail('MISSING_REVIEW_DECISIONS');
 return {mode:'PROPOSALS_ONLY',gate:'BLOCKED_NO_IMPORT',counts,unresolved:counts.pending+counts.defer,ownerApprovalVerified:false};
}
