// P07_07 offline assembly. No network or write APIs. Raw captures stay private.
import {createHash} from 'node:crypto';
import {prepareReview} from './review.mjs';
import {replay} from './dry_run.mjs';
export const digest=x=>createHash('sha256').update(JSON.stringify(x)).digest('hex');
export const SOURCES={form:{book:'1A6BOYXn75BYGVX6fLiTKoAWfh5uqYSxINWee0YwhD3o',tab:'Form Responses 1',sheetId:468518750},database:{book:'1gHAXQEa41iywlAP8K-qel2u5LVY01XWUYIe68r1w2lg',tab:'Database',sheetId:104},journal:{book:'1gHAXQEa41iywlAP8K-qel2u5LVY01XWUYIe68r1w2lg',tab:'App Journal',sheetId:206},legacy:{book:'1gHAXQEa41iywlAP8K-qel2u5LVY01XWUYIe68r1w2lg',tab:'Legacy Migration',sheetId:207},tracking:{book:'1gHAXQEa41iywlAP8K-qel2u5LVY01XWUYIe68r1w2lg',tab:'HR Tracking',sheetId:103}};
const fail=x=>{throw Error(x)};
const has=v=>v!==''&&v!==null&&v!==undefined;
const any=r=>r.some(has);
const str=v=>String(v??'');
const pad=(r,n)=>Array.from({length:n},(_,i)=>r?.[i]??'');
const trimRows=r=>{let n=r.length;while(n&&!any(r[n-1]))n--;return r.slice(0,n)};
const HEADERS=['Timestamp','Which department would you like to join?','Full Name','Phone Number','Email Address','Area of Residence','Date of Birth','Marital Status','Nationality','Current employment Status'];
const JOURNAL=['Event ID','Applicant ID','Parent revision','Part index','Part count','Payload JSON','Recorded UTC','Schema'];
const LEGACY=['Excel row','Sheet','Name','Phone','Department','Legacy status','Manual rating %','Legacy salary','Decision date','Starting date','Training','Notes','Reason','Original colours','Raw values','Migration','Review reason','Application ID','Possible Google rows'];
function header(row,expected){if(expected.some((h,i)=>str(row?.[i]).split('|')[0].trim()!==h))fail('SOURCE_HEADER_CHANGED');}
function captureSheet(c,k){const x=c.sheets?.[k],s=SOURCES[k];if(!x||x.book!==s.book||x.tab!==s.tab||x.sheetId!==s.sheetId||!Number.isSafeInteger(x.gridRows)||x.gridRows<1||!Number.isSafeInteger(x.gridCols)||x.gridCols<1||x.range!==`A1:${col(x.gridCols)}${x.gridRows}`||!Array.isArray(x.values)||x.values.length>x.gridRows||x.values.some(r=>!Array.isArray(r)||r.length>x.gridCols||r.some(v=>v!==null&&!['string','number','boolean'].includes(typeof v))))fail('SOURCE_CAPTURE_SHAPE');return x;}
export function col(n){let s='';while(n){n--;s=String.fromCharCode(65+n%26)+s;n=Math.floor(n/26)}return s;}
// Capture contract: full grid, complete API response, no inferred blank rows between returned rows.
export function assemble(c){if(c?.version!==2||typeof c.readId!=='string'||!c.readId||!c.revisionsBefore||!c.revisionsAfter||digest(c.revisionsBefore)!==digest(c.revisionsAfter))fail('SOURCE_REVISION_DRIFT');for(const book of new Set(Object.values(SOURCES).map(s=>s.book))){if(typeof c.revisionsBefore[book]!=='string'||!c.revisionsBefore[book])fail('SOURCE_REVISION_MISSING');}
 const f=captureSheet(c,'form'),d=captureSheet(c,'database'),j=captureSheet(c,'journal'),l=captureSheet(c,'legacy'),t=captureSheet(c,'tracking');
 header(f.values[0],HEADERS);header(j.values[0],JOURNAL);header(l.values[0],LEGACY);
 if(f.gridCols<127||d.gridCols<135||j.gridCols!==8||l.gridCols!==19||t.gridCols!==7)fail('SOURCE_GRID_CHANGED');
 const h=f.values[0].slice();while(h.length&&!has(h.at(-1)))h.pop();if(h.length<127||h.length>132||h.some(v=>!has(v)))fail('FORM_HEADER_WIDTH_CHANGED');
 if(h.some((v,i)=>v!==d.values[0]?.[i]))fail('DERIVED_HEADER_MISMATCH');
 if(!Array.isArray(f.unformatted)||f.unformatted.length>f.gridRows||f.unformatted.some(r=>!Array.isArray(r)||r.length>f.gridCols))fail('RAW_VALUES_REQUIRED');
 const raw=trimRows(f.values.slice(1));const numeric=trimRows(f.unformatted.slice(1));if(raw.length!==numeric.length||raw.some(r=>any(r.slice(h.length)))||numeric.some(r=>any(r.slice(h.length))))fail('FORM_RAW_WIDTH_OR_ROW_DRIFT');
 const db=trimRows(d.values.slice(1));if(db.some(r=>any(r.slice(h.length,132))||any(r.slice(135))))fail('DERIVED_UNMAPPED_COLUMNS');
 if(!Array.isArray(c.files)||c.files.some(x=>!x||!x.id)||new Set(c.files.map(x=>x.id)).size!==c.files.length)fail('FILE_METADATA_INVALID');
 const snapshot={version:1,headers:[h],formRows:raw.map(r=>pad(r,h.length)),dateSerialRows:raw.map((r,i)=>[numeric[i]?.[0]??'']),databaseRows:db.map(r=>pad(r,h.length)),databaseKeyRows:db.map(r=>pad(r,135).slice(132,135)),journalRows:trimRows(j.values.slice(1)),legacyRows:trimRows(l.values.slice(1)),files:[...c.files].sort((a,b)=>a.id.localeCompare(b.id))};
 return {snapshot,privateOriginal:{sheets:c.sheets,revisions:c.revisionsBefore,files:snapshot.files},trackingRows:trimRows(t.values.slice(1)).filter(any).length};
}
// Scan original strings and all nested historical answers; never dereference arbitrary URLs.
export function attachmentRefs(original){const refs=[],unparsed=[];function walk(v,location){if(Array.isArray(v)){v.forEach((x,i)=>walk(x,[...location,i]));return;}if(v&&typeof v==='object'){for(const [k,x] of Object.entries(v))walk(x,[...location,k]);return;}if(typeof v!=='string')return;
 const urls=v.match(/https?:\/\/[^\s<>"'\\,;]+/gi)??[];for(const u of urls){let url;try{url=new URL(u)}catch{continue;}if(!['drive.google.com','docs.google.com'].includes(url.hostname))continue;const m=url.pathname.match(/\/(?:file\/d|document\/d|spreadsheets\/d|presentation\/d|forms\/d|drawings\/d)\/([\w-]+)/);const id=m?.[1]??url.searchParams.get('id');if(!id||!/^[\w-]+$/.test(id)){unparsed.push({location,value:u});continue;}refs.push({id,location});}
 }
 const f=original.sheets.form;walk(f.values.slice(1),['form']);walk(f.unformatted.slice(1),['form_unformatted']);walk(original.sheets.legacy.values.slice(1),['legacy']);walk(original.sheets.tracking.values.slice(1),['tracking']);
 // Replay the complete multipart event chain first; historical links must not be lost.
 for(const c of replay(original.sheets.journal.values.slice(1)).chains){walk(c.history,['journal',c.id]);}
 return {refs,unparsed};}
export function compareCaptures(a,b){if(a?.readId===b?.readId)fail('INDEPENDENT_READ_IDS_REQUIRED');const x=assemble(a),y=assemble(b);if(digest(x.privateOriginal)!==digest(y.privateOriginal))fail('FULL_SOURCE_DRIFT');const review=prepareReview(x.snapshot,y.snapshot);const scan=attachmentRefs(x.privateOriginal);const meta=new Map(x.snapshot.files.map(f=>[f.id,f]));const ids=[...new Set(scan.refs.map(r=>r.id))].sort();const missing=ids.filter(id=>!meta.has(id));return {mode:'PRIVATE_SOURCE_PREPARATION',gate:'BLOCKED_NO_IMPORT',sourceSha256:digest(x.privateOriginal),original:x.privateOriginal,review,attachmentInventory:{...scan,uniqueIds:ids,missingMetadata:missing},summary:{...review.summary,trackingRows:x.trackingRows,allReferencedFiles:ids.length,missingMetadata:missing.length,unparsedDriveLinks:scan.unparsed.length,contentVerified:0}};}
