// Owner-side local rehearsal only. Inputs/outputs contain private data; never upload.
import {readFileSync} from 'node:fs';
import {planImport} from './import_plan.mjs';
import {rehearse} from './import_engine.mjs';
try{
 const [first,second,probe,review,timestamps,directory,flag,...rest]=process.argv.slice(2);
 if(!directory||rest.length||flag!==undefined&&flag!=='--resume')throw Error('INVALID_USAGE');
 const read=p=>JSON.parse(readFileSync(p,'utf8').replace(/^\uFEFF/,''));
 const plan=planImport({first:read(first),second:read(second),probe:read(probe),resume:read(review),timestamps:read(timestamps)});
 console.log(JSON.stringify(rehearse(plan,{directory,resume:flag==='--resume'}),null,2));
}catch(e){console.error('LOCAL_REHEARSAL_STOP:',/^[A-Z0-9_]+$/.test(e.message)?e.message:'LOCAL_IO_OR_INVALID_INPUT');process.exitCode=1;}
