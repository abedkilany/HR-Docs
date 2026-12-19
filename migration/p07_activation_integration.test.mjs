import test from 'node:test';
import assert from 'node:assert/strict';
import {DatabaseSync} from 'node:sqlite';
import {createHash} from 'node:crypto';
import {readFileSync} from 'node:fs';
import {activateP07} from '../cloudflare/p07_activation.mjs';

const labels=['Data Entry | ادخال بيانات','data','Marketing | تسويق','market','Accounting | محاسبة','Manager/Supervisor | مدير','manager','Cashier | كاشير','cash','Procurement/Purchasing | المشتريات','buy','Warehouse | المستودع','warehouse','sales','Fresh Food (frifge, meats, vegetables) | الأغذية الطازجة(قسم البرادات-لحوم-خضار)','fresh','موارد بشرية | Human Resources (HR)','Events | الفعاليات','events','other'];
const digest=x=>createHash('sha256').update(x).digest('hex');
const statuses=[...Array(406).fill('new'),...Array(31).fill('review'),...Array(18).fill('rejected'),...Array(7).fill('approved'),...Array(4).fill('hold'),...Array(3).fill('interview'),'hired','hired','noShow','noShow','noShow'];
function fixture(){
 const sqlite=new DatabaseSync(':memory:');sqlite.exec(`PRAGMA foreign_keys=ON;
  CREATE TABLE p07_trial_records(id TEXT PRIMARY KEY,source_key TEXT NOT NULL UNIQUE,deleted INTEGER NOT NULL,original_job TEXT NOT NULL,original_state_json TEXT NOT NULL,full_name TEXT NOT NULL,phone TEXT NOT NULL,email TEXT NOT NULL,pending_attachments INTEGER NOT NULL);
  CREATE TABLE p07_drive_plan(file_key TEXT PRIMARY KEY,record_id TEXT NOT NULL REFERENCES p07_trial_records(id),state TEXT NOT NULL,destination_id TEXT,verified_sha256 TEXT,verified_bytes INTEGER);
  CREATE TABLE hr_audit_events(id TEXT PRIMARY KEY,actor_user_id TEXT,action TEXT,entity_type TEXT,entity_id TEXT,occurred_at_ms INTEGER,request_id TEXT,detail_json TEXT);
  CREATE TABLE hr_applications(id TEXT PRIMARY KEY,source TEXT NOT NULL); INSERT INTO hr_applications VALUES('manual-a','manual'),('manual-b','manual');
  CREATE TABLE hr_attachments(id TEXT PRIMARY KEY,application_id TEXT);
 `);
 const insert=sqlite.prepare('INSERT INTO p07_trial_records VALUES(?,?,?,?,?,?,?,?,?)');const ids=[];
 statuses.forEach((status,i)=>{const id=digest('id-'+i),source=`${i%7===0?'journal':'form'}:case-${i}`;ids.push(id);insert.run(id,source,0,labels[i%labels.length],JSON.stringify(status),`Synthetic ${i}`,i<5?'1':'1234567','',0)});
 const key=digest('file-1');sqlite.prepare('INSERT INTO p07_drive_plan VALUES(?,?,?,?,?,?)').run(key,ids[5],'verified','drive-file-1',digest('bytes'),1024);
 sqlite.exec(readFileSync(new URL('./p07_activation_schema.sql',import.meta.url),'utf8'));
 const DB={prepare(sql){let params=[];const stmt={bind(...x){params=x;return stmt},async first(){return sqlite.prepare(sql).get(...params)??null},async all(){return {results:sqlite.prepare(sql).all(...params)}},async run(){const r=sqlite.prepare(sql).run(...params);return {meta:{changes:Number(r.changes)}}}};return stmt},async batch(statements){sqlite.exec('BEGIN IMMEDIATE');try{for(const s of statements)await s.run();sqlite.exec('COMMIT')}catch(e){sqlite.exec('ROLLBACK');throw e}}};
 return {db:sqlite,env:{DB},ids,key};
}

test('single activation transaction creates eligible records and links only verified attachments',async()=>{const f=fixture(),r=await activateP07(f.env,'owner');assert.equal(r.state,'complete');assert.equal(r.activated,464);assert.equal(r.historical_only,10);assert.equal(r.linked_files,1);assert.equal(f.db.prepare('SELECT COUNT(*) n FROM p07_operational_applications').get().n,464);assert.equal(f.db.prepare('SELECT COUNT(*) n FROM p07_operational_attachments').get().n,1);assert.equal(f.db.prepare('SELECT COUNT(*) n FROM hr_applications').get().n,2);assert.equal(f.db.prepare('PRAGMA foreign_key_check').all().length,0);assert.equal(f.db.prepare('SELECT COUNT(*) n FROM p07_operational_applications WHERE status IN (\'hired\',\'noShow\')').get().n,0);});
test('activation replay is idempotent',async()=>{const f=fixture();await activateP07(f.env,'owner');const r=await activateP07(f.env,'owner');assert.deepEqual(r,{state:'complete',activated:464,historical_only:10,linked_files:1});assert.equal(f.db.prepare('SELECT COUNT(*) n FROM p07_operational_applications').get().n,464);assert.equal(f.db.prepare('SELECT COUNT(*) n FROM hr_audit_events').get().n,1)});
