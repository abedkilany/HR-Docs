import {DatabaseSync} from 'node:sqlite';
import {readFileSync} from 'node:fs';
const db=new DatabaseSync(':memory:');
try{db.exec('PRAGMA foreign_keys=OFF');db.exec(readFileSync(process.argv[2],'utf8'));db.exec('PRAGMA foreign_keys=ON');
 const read=n=>{const b=Buffer.concat(db.prepare('SELECT content_b64 FROM p07_trial_chunks WHERE section=? ORDER BY ordinal').all(n).map(x=>Buffer.from(x.content_b64,'base64')));return JSON.parse(b.toString('utf8'))};
 const review=read('review'),plan=read('attachment_plan'),byRow=new Map(review.records.filter(r=>!r.deleted).map(r=>[r.raw?.row,r.id]));
 const counts={};for(const e of plan.entries){if(!['runtime_candidate','blocked'].includes(e.disposition))continue;const rows=[...new Set((e.locations??[]).filter(x=>x[0]==='form').map(x=>x[1]+2).filter(n=>byRow.has(n)))],n=rows.length;counts[e.disposition]??={files:0,noFormRow:0,oneRecord:0,multipleRecords:0};counts[e.disposition].files++;if(n===0)counts[e.disposition].noFormRow++;else if(n===1)counts[e.disposition].oneRecord++;else counts[e.disposition].multipleRecords++;}
 const active=review.records.filter(r=>!r.deleted),mapped=active.map(r=>r.raw?.row).filter(Number.isSafeInteger);console.log(JSON.stringify({entries:plan.entries.length,links:plan.links?.length??null,unparsed:plan.unparsed?.length??null,entryKeys:Object.keys(plan.entries[0]??{}),linkKeys:Object.keys(plan.links?.[0]??{}),reviewRecords:review.records.length,activeRecords:active.length,recordRows:mapped.length,uniqueRows:new Set(mapped).size,rowMin:Math.min(...mapped),rowMax:Math.max(...mapped),counts}));
}finally{db.close()}
