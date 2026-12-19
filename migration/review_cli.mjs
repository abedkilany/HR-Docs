// Local-only. No network. Use a restricted local directory, not a shared/synced folder.
import {readFileSync,mkdirSync,writeFileSync} from 'node:fs';
import {join} from 'node:path';
import {prepareReview,validateDecisions} from './review.mjs';
const read=p=>JSON.parse(readFileSync(p,'utf8'));
try{
 const [cmd,...args]=process.argv.slice(2);
 if(cmd==='prepare'&&args.length===3){const [a,b,out]=args;const result=prepareReview(read(a),read(b));
  // Fresh directory, no overwrite. POSIX permissions are supplementary; Windows ACLs must be set separately.
  mkdirSync(out,{mode:0o700});
  for(const [name,obj] of [['PRIVATE_manifest.json',result.manifest],['PRIVATE_decisions.json',result.decisions],['summary.json',result.summary]])writeFileSync(join(out,name),JSON.stringify(obj,null,2)+'\n',{flag:'wx',mode:0o600});
  console.log(JSON.stringify(result.summary,null,2));
 }else if(cmd==='validate'&&args.length===2){console.log(JSON.stringify(validateDecisions(read(args[0]),read(args[1])),null,2));}
 else throw Error('INVALID_USAGE');
}catch(e){console.error('REVIEW_STOP:',/^[A-Z0-9_]+$/.test(e.message)?e.message:'LOCAL_IO_OR_INVALID_INPUT');process.exitCode=1;}
