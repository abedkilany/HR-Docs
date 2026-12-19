// P07_02/03 — offline read-only planner. No network, SQL, OAuth, or import.
import {createHash} from 'node:crypto';
import {readFileSync} from 'node:fs';
import {pathToFileURL} from 'node:url';
const hash=x=>createHash('sha256').update(JSON.stringify(x)).digest('hex');
const text=x=>String(x??'');
const norm=x=>text(x).normalize('NFKC').trim().toLowerCase().replace(/\s+/g,' ');
const phone=x=>text(x).replace(/\D/g,'');
const present=x=>x!==null&&x!==undefined&&x!=='';
const pad=(r,n)=>Array.from({length:n},(_,i)=>r?.[i]??'');
const allowed=new Set(['new','review','hold','interview','approved','rejected']);
const mime=new Set(['application/pdf','image/jpeg','image/png']);
function fail(code){throw new Error(code)}
function rows(s,k){if(!Array.isArray(s[k])||s[k].some(x=>!Array.isArray(x)))fail('INVALID_'+k);return s[k]}
function serialDate(v){if(typeof v!=='number'||!Number.isFinite(v)||v<1||v>2958465)return '';return new Date(Date.UTC(1899,11,30)+Math.floor(v)*86400000).toISOString().slice(0,10)}
function count(xs,fn){const m={};for(const x of xs){const k=fn(x);m[k]=(m[k]??0)+1}return m}
export function replay(journal){
  const events=new Map(),groups=new Map();
  for(const r of journal){if(!present(r[0])){if(r.some(present))fail('JOURNAL_ROW_WITHOUT_ID');continue}
    const [event,id,parent,index,total,payload,recorded,schema]=r;
    if(!present(id)||!Number.isInteger(Number(index))||!Number.isInteger(Number(total))||Number(total)<1||Number(index)<0||!present(payload)||!present(schema))fail('JOURNAL_ENVELOPE_INVALID');
    if(String(schema)!=='1')fail('JOURNAL_SCHEMA_UNSUPPORTED');
    const key=text(event),ev=events.get(key)??{id:text(id),parent:text(parent),total:Number(total),schema:text(schema),recorded:text(recorded),parts:new Map()};
    if(ev.id!==text(id)||ev.parent!==text(parent)||ev.total!==Number(total)||ev.schema!==text(schema)||ev.recorded!==text(recorded)||ev.parts.has(Number(index)))fail('JOURNAL_PART_CONFLICT');
    ev.parts.set(Number(index),text(payload));events.set(key,ev);
  }
  for(const [event,ev] of events){if(ev.parts.size!==ev.total)fail('JOURNAL_PART_MISSING');const indexes=[...ev.parts.keys()].sort((a,b)=>a-b);if(![0,1].includes(indexes[0])||indexes.some((x,i)=>x!==indexes[0]+i))fail('JOURNAL_PART_INDEX');
    try{ev.payload=JSON.parse(indexes.map(i=>ev.parts.get(i)).join(''))}catch{fail('JOURNAL_JSON_INVALID')}
    if(!ev.payload||text(ev.payload.id)!==ev.id)fail('JOURNAL_ID_MISMATCH');
    let group=groups.get(ev.id)??[];group.push(event);groups.set(ev.id,group);
  }
  const chains=[];
  for(const [id,group] of [...groups].sort(([a],[b])=>a.localeCompare(b))){const roots=group.filter(k=>!events.get(k).parent);if(roots.length!==1)fail('JOURNAL_ROOT_CONFLICT');const child=new Map();
    for(const k of group){const parent=events.get(k).parent;if(!parent)continue;if(!events.has(parent)||events.get(parent).id!==id||child.has(parent))fail('JOURNAL_PARENT_OR_FORK');child.set(parent,k)}
    let k=roots[0],seen=new Set(),ordered=[];while(k){if(seen.has(k))fail('JOURNAL_CYCLE');seen.add(k);ordered.push(events.get(k).payload);k=child.get(k)}
    if(seen.size!==group.length)fail('JOURNAL_DISCONNECTED');
    const latest=ordered.at(-1); // No inferred restore: any previous deletion blocks an apparently active tail.
    if(ordered.some(p=>present(p.deletedAt))&&!present(latest.deletedAt))fail('JOURNAL_RESTORE_REQUIRES_REVIEW');
    chains.push({id,latest,history:ordered});
  }return {eventCount:events.size,chains};
}
export function plan(snapshot,repeat){
  if(!snapshot||snapshot.version!==1||!repeat||repeat.version!==1)fail('SNAPSHOT_VERSION_REQUIRED');
  if(hash(snapshot)!==hash(repeat))fail('SOURCE_CHANGED_BETWEEN_READS');
  const headers=rows(snapshot,'headers')[0]??[],raw=rows(snapshot,'formRows'),dates=rows(snapshot,'dateSerialRows'),db=rows(snapshot,'databaseRows'),keys=rows(snapshot,'databaseKeyRows'),legacy=rows(snapshot,'legacyRows');
  if(headers.length<10||raw.length!==dates.length||db.length!==keys.length)fail('SNAPSHOT_SHAPE');
  const dbMap=new Map(),dbIds=new Set();
  for(let i=0;i<db.length;i++){const id=text(keys[i]?.[0]);if(!id){if(present(db[i]?.[0]))fail('DATABASE_ID_MISSING');continue}if(dbIds.has(id))fail('DATABASE_ID_DUPLICATE');dbIds.add(id);let sig=JSON.stringify(pad(db[i],headers.length));let a=dbMap.get(sig)??[];a.push(id);dbMap.set(sig,a)}
  const forms=new Map(),used=new Set();
  for(let i=0;i<raw.length;i++){const r=raw[i];if(!present(r[0])){if(r.some(present))fail('FORM_ROW_WITHOUT_TIMESTAMP');continue}const candidates=dbMap.get(JSON.stringify(pad(r,headers.length)))??[];if(candidates.length!==1||used.has(candidates[0]))fail('FORM_DATABASE_MATCH_AMBIGUOUS');used.add(candidates[0]);forms.set(i+2,{id:candidates[0],row:r,date:serialDate(dates[i]?.[0]),overlay:null})}
  if(used.size!==dbIds.size)fail('DATABASE_UNMATCHED');
  const {eventCount,chains}=replay(rows(snapshot,'journalRows')),extras=[],deleted=[],exceptions=[],overlays=new Set();
  for(const c of chains){const p=c.latest;if(p.source==='form'){const m=text(p.sourceRef).match(/^Form Responses 1!(\d+)$/),f=m&&forms.get(Number(m[1]));
    if(!f||!f.date||f.date!==p.date||!phone(p.phone)||phone(p.phone)!==phone(f.row[3])||!norm(p.email)||norm(p.email)!==norm(f.row[4])||!norm(f.row[2])||![p.ar,p.en].map(norm).includes(norm(f.row[2]))||!norm(p.sourceDepartment)||norm(p.sourceDepartment)!==norm(f.row[1])||overlays.has(f.id))fail('FORM_JOURNAL_LINK_UNVERIFIED');
    f.overlay=c;overlays.add(f.id);
  }else if(['manual','excel'].includes(p.source)){if(present(p.deletedAt))deleted.push(c);else extras.push(c)}else fail('JOURNAL_SOURCE_UNSUPPORTED')}
  const records=[...forms.values()].filter(f=>!present(f.overlay?.latest.deletedAt)).map(f=>({id:f.id,p:f.overlay?.latest,row:f.row,kind:'form'})).concat(extras.map(c=>({id:c.id,p:c.latest,kind:c.latest.source})));
  const ids=new Set();for(const r of records){if(ids.has(r.id))fail('TARGET_ID_COLLISION');ids.add(r.id);if(r.p&&!allowed.has(r.p.state))exceptions.push({type:'state_mapping',key:r.id});if(r.kind!=='form'){const p=r.p;if([...forms.values()].some(f=>(phone(p.phone)&&phone(p.phone)===phone(f.row[3]))||(norm(p.email)&&norm(p.email)===norm(f.row[4]))))exceptions.push({type:'possible_contact_overlap',key:r.id})}}
  const knownLegacyIds=new Set(chains.map(c=>c.id)),review=[];
  for(let i=0;i<legacy.length;i++){const r=legacy[i];if(!r.some(present))continue;const disposition=text(r[15]);if(disposition.startsWith('REVIEW')){review.push(r);continue}if(!/^(ADDED|MERGED)/.test(disposition)||!knownLegacyIds.has(text(r[17])))fail('EXCEL_PROVENANCE_UNRESOLVED')}
  const reviewTypes=count(review,r=>{const ph=phone(r[3]),n=norm(r[2]);if(!ph)return 'missing_phone';let contact=0,exact=0;for(const x of records){const p=x.p,src=x.row;let other=phone(p?.phone??src?.[3]);if(ph!==other)continue;contact++;if(n&&[p?.ar,p?.en,src?.[2]].map(norm).includes(n))exact++}return exact>1?'multiple_name_phone':exact===1?'one_name_phone':contact?'phone_only':'no_phone_match'});
  const links=new Set(),cvRows=new Set();let cvCells=0;
  const cols=headers.flatMap((h,i)=>/CV Link|السيرة الذاتية/i.test(text(h))?[i]:[]);
  for(const [row,f] of forms)for(const i of cols){let s=text(f.row[i]).trim();if(!s)continue;cvCells++;cvRows.add(row);let matches=[...s.matchAll(/(?:[?&]id=|\/file\/d\/)([A-Za-z0-9_-]+)/g)];if(!matches.length)fail('CV_LINK_UNPARSED');matches.forEach(m=>links.add(m[1]))}
  if(!Array.isArray(snapshot.files))fail('FILE_METADATA_REQUIRED');const files=new Map();for(const f of snapshot.files){if(!f.id||files.has(f.id))fail('FILE_METADATA_DUPLICATE');files.set(f.id,f)}
  let totalBytes=0,unknownSize=0,missing=0,unsupported=0,oversized=0,downloadDenied=0,eligible=0;for(const id of links){const f=files.get(id);if(!f){missing++;continue}const n=Number(f.size);const unknown=!present(f.size)||!Number.isSafeInteger(n)||n<1;if(unknown)unknownSize++;else totalBytes+=n;if(!mime.has(f.mime_type))unsupported++;if(n>10485760)oversized++;if(f.can_download!==true)downloadDenied++;if(!unknown&&mime.has(f.mime_type)&&n<=10485760&&f.can_download===true)eligible++}
  return {mode:'READ_ONLY_NO_IMPORT',snapshotSha256:hash(snapshot),formRows:forms.size,events:eventCount,chains:chains.length,verifiedFormOverlays:overlays.size,activeProvisional:records.length,tombstones:deleted.length+[...forms.values()].filter(f=>present(f.overlay?.latest.deletedAt)).length,excelReview:review.length,reviewTypes,reviewReasons:count(review,r=>text(r[16])),exceptionCounts:count(exceptions,e=>e.type),files:{links:links.size,cvCells,cvRows:cvRows.size,missing,unsupported,unknownSize,oversized,downloadDenied,metadataEligible:eligible,knownBytes:totalBytes,unlinkedMetadata:[...files.keys()].filter(id=>!links.has(id)).length,contentVerified:0},gate:'BLOCKED_PENDING_OWNER_REVIEW_TARGET_MAPPING_QUOTA_AND_CONTENT_CHECKS'};
}
if(process.argv[1]&&import.meta.url===pathToFileURL(process.argv[1]).href){try{if(process.argv.length!==4)fail('USAGE_NODE_DRY_RUN_SNAPSHOT1_JSON_SNAPSHOT2_JSON');const [a,b]=process.argv.slice(2).map(p=>JSON.parse(readFileSync(p,'utf8')));console.log(JSON.stringify(plan(a,b),null,2))}catch(e){console.error('DRY_RUN_STOP:',/^[A-Z0-9_]+$/.test(e.message)?e.message:'INVALID_INPUT_OR_READ_FAILURE');process.exitCode=1}}
