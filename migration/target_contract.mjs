// Offline only; never imports runtime or executes SQL against remote D1.
import {readFileSync,writeFileSync} from 'node:fs';
import {createHash} from 'node:crypto';
import {DatabaseSync} from 'node:sqlite';
import {runInNewContext} from 'node:vm';
import {fileURLToPath} from 'node:url';
const hash=s=>createHash('sha256').update(s).digest('hex');
const symbols=['P02_001','P02_002_SQL','P02_003','P02_004','P03_005','P03_006','P04_007','P04_008','P05_009','P05_010','P05_011'];
export function contract(source){
 const db=new DatabaseSync(':memory:');
 try{
  const ledger=symbols.map((name,i)=>{
   const expression=source.match(new RegExp('^const '+name+'\\s*=\\s*([\\s\\S]*?'+(i===1?'";':'\\];')+')','m'))?.[1];
   if(!expression||expression.includes('${'))throw Error('MIGRATION_LITERAL_MISSING:'+name);
   // Evaluate only the checked-in migration literal, not the Worker or its routes.
   const value=runInNewContext('('+expression.slice(0,-1)+')',Object.create(null),{timeout:100,contextCodeGeneration:{strings:false,wasm:false}});
   const sql=i===1?[value]:value;
   if(!Array.isArray(sql)||!sql.every(q=>typeof q==='string'&&/^(CREATE|ALTER) /i.test(q)))throw Error('INVALID_LITERAL:'+name);
   const digest=i===0?source.match(/^const P02_001_HASH = '([a-f0-9]{64})';/m)?.[1]:hash(i===1?value:JSON.stringify(value));
   if(!digest)throw Error('FOUNDATION_DIGEST_MISSING');
   for(const statement of sql)db.exec(statement);
   return {version:i+1,digest};
  });
  const schema=db.prepare("SELECT name,type,sql FROM sqlite_schema WHERE name GLOB 'hr_*' AND sql IS NOT NULL ORDER BY type,name").all();
  return {source_sha256:hash(source),ledger,schema};
 }finally{db.close();}
}
if(process.argv[1]&&fileURLToPath(import.meta.url)===process.argv[1]){
 const source=readFileSync(new URL('../cloudflare/p05_backend.mjs',import.meta.url),'utf8');
 const out=contract(source);writeFileSync(new URL('./target_contract.json',import.meta.url),JSON.stringify(out,null,2)+'\n');
 console.log(`Expected ${out.ledger.length} migrations; ${out.schema.length} schema objects (local SQLite).`);
}
