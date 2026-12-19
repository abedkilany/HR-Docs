// Candidate for one D1 binding batch on an isolated copy only. No deployed route or live release.
import {readFileSync} from 'node:fs';
import {digest} from './source_snapshot.mjs';
import {schema as remoteSchema} from './remote_d1.mjs';
import {schema as runtimeSchema} from '../cloudflare/historical_schema.mjs';
import {ddl as trialSchema} from './p07_trial.mjs';
const contract=JSON.parse(readFileSync(new URL('./target_contract.json',import.meta.url),'utf8'));
const names=['hr_applications','hr_application_history','hr_application_workflow','hr_attachments','hr_portal_application_links'];
const next=n=>'p07_next_'+n;
const table=n=>contract.schema.find(s=>s.type==='table'&&s.name===n).sql;
const index=contract.schema.filter(s=>s.type==='index'&&names.some(n=>s.sql.includes(' ON '+n+'(')));
const q=(sql,...params)=>({sql,params});
const fail=c=>{throw Error(c)};
const equal=(a,b)=>JSON.stringify(a)===JSON.stringify(b);
const guard='p07_cloud_schema_guard';
const guardDDL=`CREATE TABLE ${guard}(id INTEGER PRIMARY KEY CHECK(id=1),ok INTEGER NOT NULL CHECK(ok=1))`;
const ledgerDDL='CREATE TABLE p07_cloud_schema_release(id INTEGER PRIMARY KEY CHECK(id=1),version INTEGER NOT NULL CHECK(version=1),migration_sha256 TEXT NOT NULL CHECK(length(migration_sha256)=64))';
function newDDL(n){let sql=table(n).replace('CREATE TABLE '+n+' (','CREATE TABLE '+next(n)+' (');for(const ref of names)sql=sql.replaceAll('REFERENCES '+ref+'(','REFERENCES '+next(ref)+'(');if(n===names[0]){const old=sql;sql=sql.replace("CHECK(source='manual')","CHECK(source IN ('manual','legacy:form','legacy:journal','legacy:database'))");if(old===sql)fail('SOURCE_CONSTRAINT_DRIFT');}return sql;}
const expectedRows=xs=>xs.map(sql=>{const m=sql.match(/^CREATE (?:UNIQUE )?(TABLE|INDEX) (\w+)/);if(!m)fail('UNKNOWN_SCHEMA');return {name:m[2],type:m[1].toLowerCase(),sql};});
const optionalP01=expectedRows([
 "CREATE TABLE p01_oauth_state (state TEXT PRIMARY KEY, verifier TEXT NOT NULL, expires INTEGER NOT NULL)",
 "CREATE TABLE p01_storage (id INTEGER PRIMARY KEY CHECK(id=1), refresh_cipher TEXT NOT NULL)",
 "CREATE TABLE p01_backup_source (id TEXT PRIMARY KEY, label TEXT NOT NULL, revision INTEGER NOT NULL)",
 "CREATE TABLE p01_backup_restored (id TEXT PRIMARY KEY, label TEXT NOT NULL, revision INTEGER NOT NULL)"
]);
const baseline=contract.schema.map(({name,type,sql})=>({name,type,sql}));
const rowSet=x=>JSON.stringify(x.map(({name,type,sql})=>({name,type,sql})).sort((a,b)=>a.name.localeCompare(b.name)));
const checkSQL=`NOT EXISTS(SELECT name,type,sql FROM sqlite_schema WHERE sql IS NOT NULL AND name<>'_cf_KV' AND name NOT GLOB 'sqlite_*' AND name<>'${guard}' EXCEPT SELECT json_extract(value,'$.name'),json_extract(value,'$.type'),json_extract(value,'$.sql') FROM json_each(?)) AND NOT EXISTS(SELECT json_extract(value,'$.name'),json_extract(value,'$.type'),json_extract(value,'$.sql') FROM json_each(?) EXCEPT SELECT name,type,sql FROM sqlite_schema WHERE sql IS NOT NULL)`;
const assertSQL=(condition,...params)=>q(`INSERT INTO ${guard}(id,ok) SELECT 1,CASE WHEN ${condition} THEN 1 ELSE 0 END`,...params);
const clear=q(`DELETE FROM ${guard} WHERE id=1`);
// No dynamic user SQL. Unknown schema objects (including extra dependencies) block the batch.
export function schemaCandidate({quarantine=false,runtime=false,trial=false}={}){
 if(runtime&&!quarantine)fail('INVALID_SCHEMA_PHASE');
 const required=[...baseline,...(trial?expectedRows(trialSchema):[]),...(quarantine?expectedRows(remoteSchema):[]),...(runtime?expectedRows(runtimeSchema):[])];
 const expected=rowSet(required),allowed=rowSet([...required,...optionalP01]);
 const ledger=JSON.stringify(contract.ledger);
 const ledgerCheck=`NOT EXISTS(SELECT version,digest FROM hr_schema_migrations EXCEPT SELECT json_extract(value,'$.version'),json_extract(value,'$.digest') FROM json_each(?)) AND NOT EXISTS(SELECT json_extract(value,'$.version'),json_extract(value,'$.digest') FROM json_each(?) EXCEPT SELECT version,digest FROM hr_schema_migrations)`;
 const copyCheck=names.map(n=>`(SELECT COUNT(*) FROM ${n})=(SELECT COUNT(*) FROM ${next(n)}) AND NOT EXISTS(SELECT * FROM ${n} EXCEPT SELECT * FROM ${next(n)}) AND NOT EXISTS(SELECT * FROM ${next(n)} EXCEPT SELECT * FROM ${n})`).join(' AND ');
 const statements=[q('PRAGMA defer_foreign_keys=ON'),q(guardDDL),assertSQL(checkSQL+' AND '+ledgerCheck,allowed,expected,ledger,ledger),clear,...names.map(n=>q(newDDL(n))),...names.map(n=>q(`INSERT INTO ${next(n)} SELECT * FROM ${n}`)),assertSQL(copyCheck),clear,...names.slice(1).reverse().map(n=>q(`DROP TABLE ${n}`)),q(`DROP TABLE ${names[0]}`),...names.map(n=>q(`ALTER TABLE ${next(n)} RENAME TO ${n}`)),...index.map(x=>q(x.sql)),q(ledgerDDL)];
 const hash=digest(statements);statements.push(q('INSERT INTO p07_cloud_schema_release VALUES(1,1,?)',hash),q(`DROP TABLE ${guard}`));return {status:'CANDIDATE_NOT_RELEASED',hash,statements};
}
// The documented D1 binding batch() transaction, not REST or PRAGMA foreign_keys=OFF.
// This is a candidate runner for a disposable test binding. No production Worker imports it.
export async function rehearseSchemaBinding(db,options={}){
 const candidate=schemaCandidate(options);const prepared=candidate.statements.map(s=>{const p=db.prepare(s.sql);return s.params.length?p.bind(...s.params):p;});
 const r=await db.batch(prepared);if(!Array.isArray(r)||r.length!==prepared.length||r.some(x=>x?.success!==true))fail('SCHEMA_BATCH_UNKNOWN_STOP');
 const check=await db.prepare('SELECT version,migration_sha256 FROM p07_cloud_schema_release WHERE id=1').first();if(!equal(check,{version:1,migration_sha256:candidate.hash}))fail('SCHEMA_RECEIPT_MISMATCH');return {status:'CANDIDATE_BATCH_RECONCILED',hash:candidate.hash};
}
