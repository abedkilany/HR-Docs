import {DatabaseSync} from 'node:sqlite';
import {readFileSync} from 'node:fs';
const db=new DatabaseSync(':memory:');
try{db.exec('PRAGMA foreign_keys=OFF');db.exec(readFileSync(process.argv[2],'utf8'));db.exec('PRAGMA foreign_keys=ON');
 const types=db.prepare("SELECT json_extract(metadata_json,'$.metadata.mime_type') mime,count(*) n,sum(bytes) bytes,max(bytes) max_bytes FROM p07_trial_files WHERE runtime_candidate=1 GROUP BY 1").all();
 const sample=db.prepare("SELECT json_extract(metadata_json,'$.metadata') meta FROM p07_trial_files WHERE runtime_candidate=1 LIMIT 1").get().meta;
 console.log(JSON.stringify({types,metadataKeys:Object.keys(JSON.parse(sample)),nestedMetadataKeys:Object.keys(JSON.parse(sample).metadata??{}),metadataHasName:typeof JSON.parse(sample).metadata?.name==='string',metadataHasMd5:typeof JSON.parse(sample).metadata?.md5==='string',metadataHasVersion:typeof JSON.parse(sample).metadata?.version==='string'}));
}finally{db.close()}
