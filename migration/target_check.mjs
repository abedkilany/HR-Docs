import {readFileSync} from 'node:fs';
import {fileURLToPath} from 'node:url';
import {createHash} from 'node:crypto';
const hash=s=>createHash('sha256').update(s).digest('hex');
export const DEV_ID='0ef4df2e-ae62-471e-babf-8c2e651de930';
export function checkConfig(c){
 const d=c.d1_databases;
 if(c.name!=='ali-baba-hr-v050-dev'||!Array.isArray(d)||d.length!==1||d[0].database_id!==DEV_ID||d[0].database_name!==c.name||d[0].binding!=='DB'||c.env)throw Error('DEV_CONFIG_MISMATCH');
}
export function inspect(raw,expected){
 if(!Array.isArray(raw)||raw.length!==1||raw[0].success!==true||!Array.isArray(raw[0].results))throw Error('INVALID_PROBE_RESULT');
 const groups={schema:[],ledger:[],department:[],job:[],counts:[]};
 for(const row of raw[0].results){if(!Object.hasOwn(groups,row.kind)||typeof row.payload!=='string')throw Error('INVALID_PROBE_ROW');groups[row.kind].push(JSON.parse(row.payload));}
 const issues=[];
 function compare(actual,wanted,key,fields,kind){
  const a=new Map(actual.map(x=>[x[key],x]));
  if(a.size!==actual.length)issues.push(kind+':duplicate');
  for(const e of wanted){const r=a.get(e[key]);if(!r)issues.push(kind+':missing:'+e[key]);else if(fields.some(f=>r[f]!==e[f]))issues.push(kind+':different:'+e[key]);a.delete(e[key]);}
  for(const k of a.keys())issues.push(kind+':unexpected:'+k);
 }
 compare(groups.schema,expected.schema,'name',['type','sql'],'schema');compare(groups.ledger,expected.ledger,'version',['digest'],'ledger');
 const id=x=>typeof x==='string'&&/^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$/i.test(x);
 const deps=new Map(groups.department.map(d=>[d.id,d]));const jobs=new Set(groups.job.map(j=>j.id));
 if(deps.size!==groups.department.length||jobs.size!==groups.job.length||groups.department.some(d=>!id(d.id)||![0,1].includes(d.enabled)||typeof d.code!=='string')||groups.job.some(j=>!id(j.id)||!deps.has(j.department_id)||![0,1].includes(j.enabled)))issues.push('catalog:invalid');
 const c=groups.counts[0];const countKeys=['applications','workflow','attachments','attachment_bytes','portal_submissions'];
 if(groups.counts.length!==1||!c||countKeys.some(k=>!Number.isSafeInteger(c[k])||c[k]<0))throw Error('INVALID_COUNTS');
 if(c.workflow>c.applications)issues.push('counts:workflow_exceeds_applications');
 return {schema_status:issues.length?'BLOCKED':'PASS',issues,migrations:groups.ledger.length,schema_objects:groups.schema.length,departments:deps.size,jobs:jobs.size,counts:c,catalog_sha256:hash(JSON.stringify([groups.department.sort((a,b)=>a.id.localeCompare(b.id)),groups.job.sort((a,b)=>a.id.localeCompare(b.id))])),capacity_status:'NOT_VERIFIED',import_gate:'BLOCKED'};
}
export function capacity({driveLimit,driveUsage,knownBytes,unknownFiles,extraBytes,d1Bytes,estimatedD1Growth,planConfirmed,quotaConfirmed}){
 const values=[driveLimit,driveUsage,knownBytes,unknownFiles,extraBytes,d1Bytes,estimatedD1Growth];
 if(!values.every(x=>Number.isSafeInteger(x)&&x>=0)||driveUsage>driveLimit)throw Error('INVALID_CAPACITY_INPUT');
 const driveRequired=knownBytes*2+extraBytes;const d1Projected=d1Bytes+estimatedD1Growth;
 if(!Number.isSafeInteger(driveRequired)||!Number.isSafeInteger(d1Projected))throw Error('CAPACITY_OVERFLOW');
 const blocked=unknownFiles!==0||!planConfirmed||!quotaConfirmed||driveLimit-driveUsage<driveRequired||d1Projected>500_000_000;
 return {status:blocked?'BLOCKED':'ESTIMATE_FITS',driveRequired,driveAvailable:driveLimit-driveUsage,d1Projected,import_gate:'BLOCKED'};
}
if(process.argv[1]&&fileURLToPath(import.meta.url)===process.argv[1]){
 try{
 const load=p=>JSON.parse(readFileSync(p,'utf8').replace(/^\uFEFF/,''));
 checkConfig(load(new URL('../wrangler.dev.json',import.meta.url)));
 const expected=load(new URL('./target_contract.json',import.meta.url));
 if(hash(readFileSync(new URL('../cloudflare/p05_backend.mjs',import.meta.url),'utf8'))!==expected.source_sha256)throw Error('SOURCE_CONTRACT_MISMATCH');
 const result=inspect(load(process.argv[2]),expected);console.log(JSON.stringify(result,null,2));if(result.schema_status!=='PASS')process.exitCode=2;
 }catch(e){console.error('BLOCKED: '+e.message);process.exitCode=2;}
}
