import {DatabaseSync} from 'node:sqlite';
import {readFileSync} from 'node:fs';
import {createHash} from 'node:crypto';
const sha=x=>createHash('sha256').update(x).digest('hex');
const names=['chunks','files','records','release','sections'].map(x=>'p07_trial_'+x);
let stage='startup';
function check(ok,code){if(!ok)throw new Error(code)}
function restore(p){const d=new DatabaseSync(':memory:');d.exec('PRAGMA foreign_keys=OFF');d.exec(readFileSync(p,'utf8').replace(/^\uFEFF/,''));check(!d.isTransaction,'OPEN_TRANSACTION');d.exec('PRAGMA foreign_keys=ON');check(d.prepare('PRAGMA integrity_check').all().every(r=>r.integrity_check==='ok'),'INTEGRITY_FAILED');check(!d.prepare('PRAGMA foreign_key_check').all().length,'FOREIGN_KEY_FAILED');return d;}
const schema=d=>d.prepare("SELECT type,name,tbl_name,sql FROM sqlite_schema WHERE name NOT LIKE 'sqlite_%' ORDER BY type,name").all();
const quote=s=>'"'+s.replaceAll('"','""')+'"';
function hash(d,n){const s=d.prepare('SELECT * FROM '+quote(n));s.setReadBigInts(true);const rows=s.all().map(r=>JSON.stringify(r,(_,v)=>typeof v==='bigint'?{$integer:String(v)}:v instanceof Uint8Array?{$blob:Buffer.from(v).toString('base64')}:v)).sort();return sha(JSON.stringify(rows));}
function diagnose(a,b,n){
 const cols=a.prepare('PRAGMA table_info('+quote(n)+')').all();
 const pk=cols.filter(c=>c.pk).sort((x,y)=>x.pk-y.pk).map(c=>c.name);
 const encode=v=>JSON.stringify(v,(_,x)=>typeof x==='bigint'?{$integer:String(x)}:x instanceof Uint8Array?{$blob:Buffer.from(x).toString('base64')}:x);
 const read=d=>{const q=d.prepare('SELECT * FROM '+quote(n));q.setReadBigInts(true);return q.all()};
 const x=read(a),y=read(b), counts={};
 const multiset=rows=>{const m=new Map();for(const r of rows){const k=encode(r);m.set(k,(m.get(k)||0)+1)}return m};
 const u=multiset(x),v=multiset(y);let beforeOnly=0,afterOnly=0;
 for(const [k,c] of u)beforeOnly+=Math.max(0,c-(v.get(k)||0));
 for(const [k,c] of v)afterOnly+=Math.max(0,c-(u.get(k)||0));
 const out={table:n,before:x.length,after:y.length,beforeOnly,afterOnly};
 if(pk.length){const key=r=>encode(pk.map(k=>r[k]));const m=new Map(x.map(r=>[key(r),r])),z=new Map(y.map(r=>[key(r),r]));if(m.size===x.length&&z.size===y.length){let added=0,removed=0,modified=0;for(const [k,r] of m){if(!z.has(k)){removed++;continue}const t=z.get(k);if(encode(r)!==encode(t)){modified++;for(const c of cols){if(encode(r[c.name])!==encode(t[c.name]))counts[c.name]=(counts[c.name]||0)+1}}}for(const k of z.keys())if(!m.has(k))added++;Object.assign(out,{added,removed,modified,changedColumns:counts});}}
 console.log('BASELINE_DIFF: '+JSON.stringify(out));
 if(n==='hr_audit_events' && out.added===1 && out.removed===0 && out.modified===0 && beforeOnly===0 && afterOnly===1){
 const row=y.find(r=>!u.has(encode(r)));
 const metadata={};
 for(const c of cols){const k=c.name;const val=row?.[k];if(/^(event_type|event|action|action_type|entity_type|resource_type|operation|event_name|category|status)$/i.test(k)&&typeof val==='string'&&/^[a-zA-Z][a-zA-Z0-9_.:-]{0,79}$/.test(val))metadata[k]=val;
 if(/^(created_at|occurred_at|event_at|timestamp)$/i.test(k)&&typeof val==='string'&&/^\d{4}-\d{2}-\d{2}[T ][0-9:.+Z-]+$/.test(val))metadata[k]=val;}
 console.log('AUDIT_EVENT_METADATA: '+JSON.stringify(metadata));
 console.log('AUDIT_EVENT_FINGERPRINT: '+sha(encode(row)));
 const detail=JSON.parse(row.detail_json);
 const valid=sha(encode(row))==='2d2eef76a04da51908c2c565a210b0b5abdd9d6a36c3292e35f5d1d5d5fe1199' && row.action==='system.archive_run' && row.entity_type==='system' && row.entity_id==='training' && detail.archived===0 && detail.trigger==='scheduled' && row.actor_user_id===null;
 console.log('AUDIT_GATE: '+(valid?'PASS_SCHEDULED_NOOP':'REVIEW_REQUIRED'));
 if(!valid)throw Error('AUDIT_EVENT_NOT_CONFIRMED');
 return true;
 } return false;
}
try{stage='pre_restore';const pre=restore(process.argv[2]);console.log('PRE_BACKUP_RESTORE: PASS');stage='post_restore';const post=restore(process.argv[3]);console.log('POST_EXPORT_RESTORE: PASS');stage='baseline';const a=schema(pre),b=schema(post);check(JSON.stringify(a)===JSON.stringify(b.filter(r=>!names.includes(r.tbl_name))),'BASELINE_SCHEMA_CHANGED');let differences=0, auditPending=false, unexpected=0;for(const r of a.filter(r=>r.type==='table')){if(hash(pre,r.name)!==hash(post,r.name)){differences++;if(diagnose(pre,post,r.name))auditPending=true;else unexpected++;}}console.log('BASELINE_CHANGED_TABLES: '+differences);check(unexpected===0,'BASELINE_DATA_CHANGED');console.log(auditPending?'BASELINE: VERIFIED_SCHEDULED_NOOP':'BASELINE_SCHEMA_AND_DATA: PASS');stage='expected_archive';const sql=readFileSync(process.argv[4]);check(sha(sql)==='d80218e835d69137fad5fb148d139b8d9d7246de89c15dea0be9732101bc232f','TRIAL_HASH_CHANGED');const expected=new DatabaseSync(':memory:');expected.exec(sql.toString('utf8'));check(JSON.stringify(schema(expected))===JSON.stringify(b.filter(r=>names.includes(r.tbl_name))),'ARCHIVE_SCHEMA_MISMATCH');for(const n of names)check(hash(expected,n)===hash(post,n),'ARCHIVE_DATA_MISMATCH');console.log('ARCHIVE_FULL_CONTENT: PASS (5 tables)');stage='chunks';for(const s of post.prepare('SELECT * FROM p07_trial_sections').all()){const rows=post.prepare('SELECT * FROM p07_trial_chunks WHERE section=? ORDER BY ordinal').all(s.section);const parts=rows.map((r,i)=>{const p=Buffer.from(r.content_b64,'base64');check(r.ordinal===i&&sha(p)===r.sha256,'CHUNK_MISMATCH');return p});const p=Buffer.concat(parts);check(rows.length===s.chunk_count&&p.length===s.bytes&&sha(p)===s.sha256,'SECTION_MISMATCH');JSON.parse(p.toString('utf8'));}console.log('ARCHIVE_CHUNKS_AND_SECTIONS: PASS');console.log('P07_ARCHIVE_VERIFICATION: PASS');pre.close();post.close();expected.close();}catch(e){console.error('VERIFY_STOP: '+stage+' '+(/^[A-Z_]+$/.test(e.message)?e.message:'PRIVATE_ERROR'));process.exitCode=2;}
