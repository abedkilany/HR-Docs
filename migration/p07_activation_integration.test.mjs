import test from 'node:test';
import assert from 'node:assert/strict';
import {DatabaseSync} from 'node:sqlite';
import {records,digest} from '../cloudflare/p07_mapping_fixture.mjs';
import {readFileSync} from 'node:fs';
import {activateP07,ACTIVATION_PLAN_SHA256} from '../cloudflare/p07_activation.mjs';
import {checkMapping} from './p07_owner_mapping_check.mjs';

function fixture(){
 const sqlite=new DatabaseSync(':memory:');sqlite.exec(`PRAGMA foreign_keys=ON;
  CREATE TABLE p07_trial_records(id TEXT PRIMARY KEY,source_key TEXT NOT NULL UNIQUE,deleted INTEGER NOT NULL,original_job TEXT NOT NULL,original_state_json TEXT NOT NULL,full_name TEXT NOT NULL,phone TEXT NOT NULL,email TEXT NOT NULL,pending_attachments INTEGER NOT NULL);
  CREATE TABLE p07_drive_plan(file_key TEXT PRIMARY KEY,record_id TEXT NOT NULL REFERENCES p07_trial_records(id),state TEXT NOT NULL,kind TEXT NOT NULL DEFAULT 'copy',destination_id TEXT,verified_sha256 TEXT,verified_bytes INTEGER);
  CREATE TABLE hr_audit_events(id TEXT PRIMARY KEY,actor_user_id TEXT,action TEXT,entity_type TEXT,entity_id TEXT,occurred_at_ms INTEGER,request_id TEXT,detail_json TEXT);
  CREATE TABLE hr_applications(id TEXT PRIMARY KEY,source TEXT NOT NULL); INSERT INTO hr_applications VALUES('manual-a','manual'),('manual-b','manual');
  CREATE TABLE hr_attachments(id TEXT PRIMARY KEY,application_id TEXT);
 `);
 const insert=sqlite.prepare('INSERT INTO p07_trial_records VALUES(?,?,?,?,?,?,?,?,?)');const ids=[];
 records().forEach(r=>{ids.push(r.id);insert.run(r.id,r.source_key,r.deleted,r.original_job,r.original_state_json,r.full_name,r.phone,r.email,0)});
 const key=digest('file-1');sqlite.prepare('INSERT INTO p07_drive_plan(file_key,record_id,state,destination_id,verified_sha256,verified_bytes) VALUES(?,?,?,?,?,?)').run(key,ids[5],'verified','drive-file-1',digest('bytes'),1024);
 sqlite.exec(readFileSync(new URL('./p07_activation_schema.sql',import.meta.url),'utf8'));
 const DB={prepare(sql){let params=[];const stmt={bind(...x){params=x;return stmt},async first(){return sqlite.prepare(sql).get(...params)??null},async all(){return {results:sqlite.prepare(sql).all(...params)}},async run(){const r=sqlite.prepare(sql).run(...params);return {meta:{changes:Number(r.changes)}}}};return stmt},async batch(statements){sqlite.exec('BEGIN IMMEDIATE');try{for(const s of statements)await s.run();sqlite.exec('COMMIT')}catch(e){sqlite.exec('ROLLBACK');throw e}}};
 return {db:sqlite,env:{DB},ids,key};
}

test('single activation transaction creates eligible records and links only verified attachments',async()=>{const f=fixture(),r=await activateP07(f.env,'owner');assert.equal(r.state,'complete');assert.equal(r.activated,464);assert.equal(r.historical_only,10);assert.equal(r.linked_files,1);assert.equal(f.db.prepare('SELECT COUNT(*) n FROM p07_operational_applications').get().n,464);assert.equal(f.db.prepare('SELECT COUNT(*) n FROM p07_operational_attachments').get().n,1);assert.equal(f.db.prepare('SELECT COUNT(*) n FROM hr_applications').get().n,2);assert.equal(f.db.prepare('PRAGMA foreign_key_check').all().length,0);assert.equal(f.db.prepare('SELECT COUNT(*) n FROM p07_operational_applications WHERE status IN (\'hired\',\'noShow\')').get().n,0);});
test('activation replay is idempotent',async()=>{const f=fixture();await activateP07(f.env,'owner');const r=await activateP07(f.env,'owner');assert.deepEqual(r,{state:'complete',activated:464,historical_only:10,linked_files:1});assert.equal(f.db.prepare('SELECT COUNT(*) n FROM p07_operational_applications').get().n,464);assert.equal(f.db.prepare('SELECT COUNT(*) n FROM hr_audit_events').get().n,1)});

test('owner census drift prevents activation and leaves existing HR rows unchanged',async()=>{
 const f=fixture();f.db.prepare("UPDATE p07_trial_records SET original_job='cash' WHERE original_job='Cashier | كاشير' AND id=(SELECT id FROM p07_trial_records WHERE original_job='Cashier | كاشير' LIMIT 1)").run();
 await assert.rejects(activateP07(f.env,'owner'),/P07_OWNER_MAPPING_COUNT_DRIFT/);
 assert.equal(f.db.prepare('SELECT COUNT(*) n FROM p07_operational_applications').get().n,0);
 assert.equal(f.db.prepare('SELECT COUNT(*) n FROM hr_audit_events').get().n,0);
 assert.equal(f.db.prepare('SELECT COUNT(*) n FROM hr_applications').get().n,2);
 assert.equal(f.db.prepare('SELECT state FROM p07_activation_state').get().state,'awaiting_upload');
});

test('offline preflight and completion verify the exact census and file reconciliation',async()=>{
 const f=fixture();
 f.db.exec("CREATE TABLE p07_trial_release(id INTEGER PRIMARY KEY,excel_review INTEGER); INSERT INTO p07_trial_release VALUES(1,41); CREATE TABLE p07_drive_run(id INTEGER PRIMARY KEY,state TEXT,plan_sha256 TEXT)");
 f.db.prepare("INSERT INTO p07_drive_run VALUES(1,'awaiting_owner',?)").run(ACTIVATION_PLAN_SHA256);
 f.db.prepare("UPDATE p07_drive_plan SET state='pending',destination_id=NULL,verified_sha256=NULL,verified_bytes=NULL").run();
 const insert=f.db.prepare('INSERT INTO p07_drive_plan(file_key,record_id,state,kind) VALUES(?,?,?,?)');
 for(let i=1;i<356;i++)insert.run(digest('planned-'+i),f.ids[5],i>=354?'archive_only':'pending',i>=354?'archive_only':i>=347?'export_pdf':'copy');
 assert.equal(checkMapping(f.db).status,'P07_OWNER_MAPPING_PREFLIGHT_PASS');
 assert.throws(()=>checkMapping(f.db,{completed:true}),/P07_NOT_COMPLETE/);
 f.db.prepare("UPDATE p07_drive_plan SET state='blocked' WHERE state='pending'").run();
 f.db.prepare("UPDATE p07_drive_plan SET state='verified',destination_id='drive-file-1',verified_sha256=?,verified_bytes=1024 WHERE file_key=?").run(digest('bytes'),f.key);
 f.db.prepare("UPDATE p07_drive_run SET state='running'").run();
 await activateP07(f.env,'owner');
 f.db.prepare("UPDATE p07_drive_run SET state='complete'").run();
 assert.equal(checkMapping(f.db,{completed:true}).linkedFiles,1);
 f.db.prepare("UPDATE p07_operational_attachments SET bytes=999").run();
 assert.throws(()=>checkMapping(f.db,{completed:true}),/P07_COMPLETION_ATTACHMENT_DRIFT/);
});
