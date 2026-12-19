// Owner-side read-only reconciliation. No provider writes or private row output.
import {DatabaseSync} from 'node:sqlite';
import {createHash} from 'node:crypto';
import {readFileSync,writeFileSync,readdirSync,lstatSync} from 'node:fs';
import {join,resolve} from 'node:path';
import {fileURLToPath} from 'node:url';
const fail=code=>{throw Error(code)};
const hash=x=>createHash('sha256').update(x).digest('hex');
const knownBackup='66be309f05911a4e13119e6f99cef086c97dcd3750b2016c5919e6d152412953';
const knownId='0ef4df2e-ae62-471e-babf-8c2e651de930';
const p01=['p01_oauth_state','p01_storage','p01_backup_source','p01_backup_restored'];
const ident=s=>{if(typeof s!=='string'||!/^\w{1,128}$/.test(s))fail('UNSAFE_IDENTIFIER');return '['+s+']';};
const lit=s=>{ident(s);return "'"+s+"'";};
const compare=(a,b)=>a<b?-1:a>b?1:0;
const readJson=p=>JSON.parse(readFileSync(p,'utf8').replace(/^\uFEFF/,''));
const output=(p,v)=>writeFileSync(p,JSON.stringify(v,null,2)+'\n',{flag:'wx',mode:0o600});
export function verifyIdentity(c){if(c.name!=='ali-baba-hr-v050-dev'||c.env||c.d1_databases?.length!==1||c.d1_databases[0].database_id!==knownId||c.d1_databases[0].database_name!==c.name||c.d1_databases[0].binding!=='DB')fail('DEV_IDENTITY_MISMATCH');}
export function findSqlite(root,expectedTables){
 const files=[];
 if(!Array.isArray(expectedTables)||!expectedTables.length||new Set(expectedTables).size!==expectedTables.length)fail('INVALID_EXPECTED_TABLE_SET');
 if(lstatSync(root).isSymbolicLink())fail('RESTORE_LINK_NOT_ALLOWED');
 function visit(p,depth){
  if(depth>8)fail('RESTORE_TREE_TOO_DEEP');
  for(const f of readdirSync(p,{withFileTypes:true})){
   const x=join(p,f.name);
   if(f.isSymbolicLink()||lstatSync(x).isSymbolicLink())fail('RESTORE_LINK_NOT_ALLOWED');
   if(f.isDirectory())visit(x,depth+1);
   else if(f.isFile()&&f.name.endsWith('.sqlite'))files.push(x);
  }
 }
 visit(root,0);
 const expected=JSON.stringify([...expectedTables].sort(compare)),matches=[];
 for(const file of files){
  let db;
  try{
   db=new DatabaseSync(file,{readOnly:true});
   const tables=db.prepare("SELECT name FROM sqlite_schema WHERE type='table' AND (name GLOB 'hr_*' OR name GLOB 'p01_*') ORDER BY name").all().map(r=>r.name);
   if(JSON.stringify(tables)===expected)matches.push(file);
  }catch{fail('RESTORE_SQLITE_CANDIDATE_UNREADABLE');}finally{if(db)db.close();}
 }
 if(matches.length===0)fail('RESTORE_APP_SQLITE_NOT_FOUND');
 if(matches.length!==1)fail('RESTORE_APP_SQLITE_AMBIGUOUS');
 return matches[0];
}
const schemaFilter="(name GLOB 'hr_*' OR name GLOB 'p01_*' OR (type='index' AND (tbl_name GLOB 'hr_*' OR tbl_name GLOB 'p01_*'))) AND sql IS NOT NULL";
// Lossless integer and text/blob encoding; real formatting with 26 significant digits.
function cell(n){const c=ident(n);return `json_array(typeof(${c}),CASE typeof(${c}) WHEN 'null' THEN NULL WHEN 'real' THEN printf(char(37)||'!.26g',${c}) WHEN 'integer' THEN CAST(${c} AS TEXT) ELSE hex(CAST(${c} AS BLOB)) END)`;}
export function planQuery(db,expectedTables){const tables=db.prepare("SELECT name FROM sqlite_schema WHERE type='table' AND (name GLOB 'hr_*' OR name GLOB 'p01_*') ORDER BY name").all().map(x=>x.name);if(JSON.stringify(tables)!==JSON.stringify([...expectedTables].sort(compare)))fail('UNEXPECTED_LOCAL_TABLE_SET');
 const cols=tables.map(t=>{const x=db.prepare(`PRAGMA table_xinfo(${ident(t)})`).all();if(!x.length||x.some(c=>c.hidden!==0))fail('UNSUPPORTED_COLUMN');return [t,x.map(c=>c.name)];});
 const clauses=[`SELECT 'schema' AS kind, name AS scope, json_array(type,tbl_name,sql) AS payload FROM sqlite_schema WHERE ${schemaFilter}`,
 "SELECT 'table_set' AS kind, name AS scope, '' AS payload FROM sqlite_schema WHERE type='table' AND (name GLOB 'hr_*' OR name GLOB 'p01_*')"];
 for(const [t,cs] of cols){clauses.push(`SELECT 'count' AS kind, ${lit(t)} AS scope, CAST(COUNT(*) AS TEXT) AS payload FROM ${ident(t)}`);clauses.push(`SELECT 'row' AS kind, ${lit(t)} AS scope, json_array(${cs.map(cell).join(',')}) AS payload FROM ${ident(t)}`);}
 // D1 limits a compound statement to five SELECT terms, independent of SQL length.
 const sql=clauses.join(' UNION ALL ');const chunks=[];let current='';let terms=0;
 for(const clause of clauses){
  if(clause.length>5500)fail('QUERY_LIMIT');
  const next=current?current+' UNION ALL '+clause:clause;
  if(current&&(terms>=5||next.length>5500)){chunks.push(current);current=clause;terms=1;}
  else{current=next;terms++;}
 }
 if(current)chunks.push(current);return {sql,chunks,tables};}
export function fingerprint(rows,tables){if(!Array.isArray(rows)||rows.length>10000)fail('RESULT_LIMIT');const groups=new Map(tables.map(t=>[t,{count:null,rows:[]}])) ,schema=[],tableSet=[];let bytes=0;
 for(const r of rows){if(!r||typeof r.kind!=='string'||typeof r.scope!=='string'||typeof r.payload!=='string')fail('INVALID_RESULT_ROW');bytes+=Buffer.byteLength(r.payload);if(bytes>4_000_000)fail('RESULT_BYTES_LIMIT');if(r.kind==='schema'){schema.push(JSON.stringify([r.scope,r.payload]));continue;}if(r.kind==='table_set'){tableSet.push(r.scope);continue;}const g=groups.get(r.scope);if(!g)fail('UNEXPECTED_TABLE');if(r.kind==='count'){if(g.count!==null||!/^\d+$/.test(r.payload)||!Number.isSafeInteger(Number(r.payload)))fail('INVALID_COUNT');g.count=Number(r.payload);}else if(r.kind==='row'){g.rows.push(r.payload);}else fail('INVALID_RESULT_KIND');}
 if(JSON.stringify(tableSet.sort(compare))!==JSON.stringify([...tables].sort(compare)))fail('TABLE_SET_MISMATCH');
 if(new Set(schema).size!==schema.length||!schema.length)fail('INVALID_SCHEMA');const counts={},digests={};for(const [t,g] of groups){if(g.count===null||g.rows.length!==g.count)fail('INCOMPLETE_RESULT');counts[t]=g.count;digests[t]=hash(JSON.stringify(g.rows.sort(compare)));}return {schema:hash(JSON.stringify(schema.sort(compare))),counts,digests};}
export function compareFingerprints(a,b,tables){const different=tables.filter(t=>a.counts[t]!==b.counts[t]||a.digests[t]!==b.digests[t]);return {status:a.schema===b.schema&&!different.length?'MATCH':'DIFFERENCE',tablesCompared:tables.length,rowsLocal:Object.values(a.counts).reduce((x,y)=>x+y,0),rowsRemote:Object.values(b.counts).reduce((x,y)=>x+y,0),schema:a.schema===b.schema?'MATCH':'DIFFERENCE',tablesWithDifferences:different,importGate:'BLOCKED'};}
export function decodeRemote(s,expectedChunks=1){let a;try{a=JSON.parse(s.replace(/^\uFEFF/,''));}catch{fail('REMOTE_JSON_INVALID');}const chunks=expectedChunks===1&&Array.isArray(a)&&a.length===1&&!Array.isArray(a[0])?[a]:a;if(!Array.isArray(chunks)||chunks.length!==expectedChunks||chunks.some(c=>!Array.isArray(c)||c.length!==1||c[0]?.success!==true||!Array.isArray(c[0].results)))fail('REMOTE_QUERY_FAILED');return chunks.flatMap(c=>c[0].results);}
async function main(){const [mode,...args]=process.argv.slice(2);const root=resolve(fileURLToPath(new URL('..',import.meta.url)));verifyIdentity(readJson(join(root,'wrangler.dev.json')));const contract=readJson(join(root,'migration','target_contract.json'));const tables=[...contract.schema.filter(x=>x.type==='table').map(x=>x.name),...p01].sort(compare);if(tables.length!==25)fail('CONTRACT_TABLE_COUNT');
 if(mode==='plan'&&args.length===3){const [backup,restore,dest]=args;const bytes=readFileSync(backup);if(hash(bytes)!==knownBackup)fail('BACKUP_HASH_CHANGED');const db=new DatabaseSync(findSqlite(restore,tables),{readOnly:true});try{const p=planQuery(db,tables);const expected=fingerprint(p.chunks.flatMap(sql=>db.prepare(sql).all()),tables);output(dest,{queries:p.chunks,querySha256:hash(JSON.stringify(p.chunks)),tables,expected});console.log('LOCAL_PLAN_READY');}finally{db.close();}}
 else if(mode==='compare'&&args.length===2){const [planPath,dest]=args,p=readJson(planPath);if(hash(JSON.stringify(p.queries))!==p.querySha256||JSON.stringify(p.tables)!==JSON.stringify(tables))fail('PLAN_CHANGED');const remote=decodeRemote(readFileSync(0,'utf8'),p.queries.length);const result=compareFingerprints(p.expected,fingerprint(remote,tables),tables);output(dest,result);console.log(JSON.stringify(result,null,2));if(result.status!=='MATCH')process.exitCode=2;}else fail('USAGE');}
if(process.argv[1]&&resolve(process.argv[1])===fileURLToPath(import.meta.url)){try{await main();}catch(e){console.error('P07_STOP: '+(/^[A-Z0-9_]{1,80}$/.test(e.message)?e.message:'PRIVATE_READ_FAILED'));process.exitCode=2;}}
