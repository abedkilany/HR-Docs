import {DatabaseSync} from 'node:sqlite';
import {readFileSync} from 'node:fs';
const d=new DatabaseSync(':memory:');d.exec('PRAGMA foreign_keys=OFF');d.exec(readFileSync(process.argv[2],'utf8'));d.exec('PRAGMA foreign_keys=ON');
const section=n=>JSON.parse(Buffer.concat(d.prepare('SELECT content_b64 FROM p07_trial_chunks WHERE section=? ORDER BY ordinal').all(n).map(r=>Buffer.from(r.content_b64,'base64'))).toString('utf8'));
const m=section('review'),p=section('attachment_plan');const ex=m.items.filter(i=>i.detail.type==='excel_review');
const counts=a=>Object.fromEntries([...new Set(a)].sort().map(x=>[x,a.filter(y=>y===x).length]));
const rows=ex.map(i=>{const r=i.detail.raw,c=i.detail.candidates;return {row:i.detail.row,flag:String(r[15]??''),reason:String(r[16]??''),candidateCount:c.length,match:c.map(x=>x.match),linkedId:String(r[17]??'').length>0,possibleRows:String(r[18]??'').length>0}});
const blocked=p.entries.filter(x=>x.disposition==='blocked').map(x=>{const loc=x.locations.filter(l=>l[0]==='form');const records=new Set(loc.map(l=>m.records.find(r=>r.raw?.row===l[1]+2)?.id).filter(Boolean));return {key:x.key,mime:x.metadata?.mime_type??null,issues:x.issues,locations:loc.length,records:records.size,recordIds:[...records]}});
console.log(JSON.stringify({excel:{flags:counts(rows.map(x=>x.flag)),reasons:counts(rows.map(x=>x.reason)),candidateCounts:counts(rows.map(x=>x.candidateCount)),matchPatterns:counts(rows.map(x=>x.match.join(','))),linkedIds:counts(rows.map(x=>x.linkedId)),possibleRows:counts(rows.map(x=>x.possibleRows)),rows},blocked},null,2));d.close();
