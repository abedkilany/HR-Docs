import test from 'node:test';import assert from 'node:assert/strict';import {readFileSync} from 'node:fs';import {DatabaseSync} from 'node:sqlite';import {inspect,capacity,checkConfig} from './target_check.mjs';
const load=n=>JSON.parse(readFileSync(new URL(n,import.meta.url),'utf8'));
const expected=load('./target_contract.json');
function fixture(){const db=new DatabaseSync(':memory:');try{for(const type of ['table','index','trigger'])for(const obj of expected.schema.filter(x=>x.type===type))db.exec(obj.sql);for(const row of expected.ledger)db.prepare('INSERT INTO hr_schema_migrations VALUES(?,?,?)').run(row.version,row.digest,1);return [{success:true,results:db.prepare(readFileSync(new URL('./target_probe.sql',import.meta.url),'utf8')).all()}];}finally{db.close();}}
const input={driveLimit:1_000_000_000,driveUsage:100_000_000,knownBytes:196_121_417,unknownFiles:0,extraBytes:10_000_000,d1Bytes:10_000,estimatedD1Growth:10_000,planConfirmed:true,quotaConfirmed:true};
test('real SQLite probe matches 11 ledger entries and all expected objects',()=>{const r=inspect(fixture(),expected);assert.equal(r.schema_status,'PASS');assert.equal(r.import_gate,'BLOCKED');assert.equal(r.counts.applications,0);});
test('missing trigger blocks',()=>{const r=fixture();r[0].results=r[0].results.filter(x=>!(x.kind==='schema'&&JSON.parse(x.payload).type==='trigger'));assert.equal(inspect(r,expected).schema_status,'BLOCKED');});
test('different ledger digest blocks',()=>{const r=fixture();const x=r[0].results.find(x=>x.kind==='ledger');x.payload=JSON.stringify({...JSON.parse(x.payload),digest:'wrong'});assert.equal(inspect(r,expected).schema_status,'BLOCKED');});
test('duplicate schema blocks',()=>{const r=fixture();r[0].results.push(r[0].results[0]);assert.equal(inspect(r,expected).schema_status,'BLOCKED');});
test('invalid response fails closed',()=>assert.throws(()=>inspect([{success:false,results:[]}],expected)));
test('actual DEV configuration accepted, altered identity rejected',()=>{const c=load('../wrangler.dev.json');checkConfig(c);c.d1_databases[0].database_id='wrong';assert.throws(()=>checkConfig(c));});
test('capacity estimate with both copies and reserve',()=>{const r=capacity(input);assert.equal(r.status,'ESTIMATE_FITS');assert.equal(r.driveRequired,402242834);assert.equal(r.import_gate,'BLOCKED');});
test('unknown files or unverified quota block',()=>{for(const patch of [{unknownFiles:2},{quotaConfirmed:false},{planConfirmed:false}])assert.equal(capacity({...input,...patch}).status,'BLOCKED');});
test('insufficient Drive or D1 capacity blocks',()=>{for(const patch of [{driveUsage:800_000_000},{d1Bytes:500_000_000}])assert.equal(capacity({...input,...patch}).status,'BLOCKED');});
