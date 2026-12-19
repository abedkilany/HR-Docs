import {DatabaseSync} from 'node:sqlite';
import {readFileSync} from 'node:fs';
const db=new DatabaseSync(':memory:');
try{db.exec('PRAGMA foreign_keys=OFF');db.exec(readFileSync(process.argv[2],'utf8'));db.exec('PRAGMA foreign_keys=ON');
 const labels=db.prepare('SELECT original_job label,count(*) n FROM p07_trial_records WHERE deleted=0 GROUP BY original_job ORDER BY original_job').all();
 const b=Buffer.concat(db.prepare("SELECT content_b64 FROM p07_trial_chunks WHERE section='review' ORDER BY ordinal").all().map(r=>Buffer.from(r.content_b64,'base64'))),review=JSON.parse(b.toString()),item=review.items.find(x=>x.detail.type==='excel_review'),candidate=item?.detail.candidates?.[0],record=review.records.find(x=>x.id===candidate?.recordId);
 console.log(JSON.stringify({labels,excelStructure:{itemKeys:Object.keys(item??{}),detailKeys:Object.keys(item?.detail??{}),rawCellCount:item?.detail?.raw?.length,candidateKeys:Object.keys(candidate??{}),recordKeys:Object.keys(review.records[0]??{}),candidateRecordKeys:Object.keys(record??{}),reasonCellType:typeof item?.detail?.raw?.[16]}}));
}finally{db.close()}
