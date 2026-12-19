// Disposable restore rehearsal for the pinned DEV export. Never writes to D1.
import {readFileSync} from 'node:fs';
import {createHash} from 'node:crypto';
import {DatabaseSync} from 'node:sqlite';
import {schemaCandidate} from './cloud_schema_candidate.mjs';

const fail=x=>{throw Error(x)};
const sql=process.argv[2];if(!sql)fail('USAGE');
const db=new DatabaseSync(':memory:');
try{
 db.exec('PRAGMA foreign_keys=OFF');db.exec(readFileSync(sql,'utf8').replace(/^\uFEFF/,''));db.exec('PRAGMA foreign_keys=ON');
 if(db.prepare('PRAGMA integrity_check').get().integrity_check!=='ok'||db.prepare('PRAGMA foreign_key_check').all().length)fail('INPUT_RESTORE_FAILED');
 const tables=db.prepare("SELECT name FROM sqlite_schema WHERE type='table' AND name NOT GLOB 'sqlite_*' ORDER BY name").all().map(r=>r.name);
 const hash=n=>{const h=createHash('sha256');for(const r of db.prepare('SELECT * FROM "'+n+'" ORDER BY rowid').iterate())h.update(JSON.stringify(r));return h.digest('hex')};
 const before=new Map(tables.map(n=>[n,hash(n)]));const candidate=schemaCandidate({trial:true});
 db.exec('BEGIN IMMEDIATE');try{for(const s of candidate.statements)db.prepare(s.sql).run(...s.params);db.exec('COMMIT')}catch(e){db.exec('ROLLBACK');throw e}
 for(const [n,h] of before)if(hash(n)!==h)fail('TABLE_CONTENT_CHANGED');
 if(db.prepare('PRAGMA integrity_check').get().integrity_check!=='ok'||db.prepare('PRAGMA foreign_key_check').all().length)fail('OUTPUT_INTEGRITY_FAILED');
 const app=db.prepare("SELECT sql FROM sqlite_schema WHERE name='hr_applications'").get()?.sql;
 if(!app?.includes("CHECK(source IN ('manual','legacy:form','legacy:journal','legacy:database'))"))fail('SOURCE_CONSTRAINT_NOT_WIDENED');
 console.log(JSON.stringify({status:'SCHEMA_DEV_RESTORE_REHEARSAL_PASS',tablesPreserved:before.size,foreignKeys:'PASS',migrationSha256:candidate.hash}));
}catch(e){console.error('SCHEMA_DEV_STOP: '+(/^[A-Z0-9_]+$/.test(e.message)?e.message:'SCHEMA_OR_SQL_DRIFT'));process.exitCode=2}finally{db.close()}
