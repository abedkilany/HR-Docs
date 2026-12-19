// Owner-only local browser interface. Existing Node 22+, no installation.
import {createServer} from 'node:http';
import {randomBytes} from 'node:crypto';
import {readFileSync,mkdirSync,writeFileSync,statSync,realpathSync} from 'node:fs';
import {join,resolve} from 'node:path';
import {fileURLToPath} from 'node:url';
import {reviewSession} from './review_ui_model.mjs';
const read=p=>JSON.parse(readFileSync(p,'utf8').replace(/^\uFEFF/,''));
const html=readFileSync(new URL('./review_ui.html',import.meta.url));
const js=readFileSync(new URL('./review_ui_browser.js',import.meta.url));
export async function startReview({prepared,probe,expected,output,resume}){
 const session=reviewSession(prepared,probe,expected,resume),folder=realpathSync(output);
 if(!statSync(folder).isDirectory())throw Error('PRIVATE_OUTPUT_DIRECTORY_REQUIRED');
 const token=randomBytes(32).toString('hex'),base='/'+token+'/';let origin;
 const server=createServer(async(req,res)=>{
  const send=(status,body,type='application/json; charset=utf-8')=>{res.writeHead(status,{'Content-Type':type,'Cache-Control':'no-store','X-Content-Type-Options':'nosniff','Referrer-Policy':'no-referrer','Content-Security-Policy':"default-src 'none'; script-src 'self'; style-src 'unsafe-inline'; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'",'Cross-Origin-Resource-Policy':'same-origin','X-Frame-Options':'DENY'});res.end(body);};
  const json=(status,obj)=>send(status,JSON.stringify(obj));
  try{
   if(req.headers.host!==new URL(origin).host||!req.url.startsWith(base))return json(404,{error:'NOT_FOUND'});
   const path=req.url.slice(base.length);
   if(req.method==='GET'&&path==='')return send(200,html,'text/html; charset=utf-8');
   if(req.method==='GET'&&path==='app.js')return send(200,js,'text/javascript; charset=utf-8');
   if(req.method==='GET'&&path==='data')return json(200,session.data);
   if(req.method!=='POST'||path!=='save'||req.headers.origin!==origin||req.headers['content-type']!=='application/json')return json(403,{error:'REQUEST_REJECTED'});
   let length=0;const chunks=[];for await(const chunk of req){length+=chunk.length;if(length>4*1024*1024)return json(413,{error:'INPUT_TOO_LARGE'});chunks.push(chunk);}
   const input=JSON.parse(Buffer.concat(chunks).toString('utf8'));const {d,m,summary}=session.validate(input);
   const name='Review_'+new Date().toISOString().replace(/[:.]/g,'-')+'_'+randomBytes(4).toString('hex');const dir=join(folder,name);mkdirSync(dir,{mode:0o700});
   for(const [file,obj] of [['PRIVATE_decisions.json',d],['PRIVATE_mapping.json',m],['PRIVATE_resume.json',{manifestSha256:d.manifestSha256,sourceSha256:m.sourceSha256,catalogSha256:m.catalogSha256,excel:d.entries,mapping:m.entries}],['summary.json',summary]])writeFileSync(join(dir,file),JSON.stringify(obj,null,2)+'\n',{flag:'wx',mode:0o600});
   return json(200,{folder:name,summary});
  }catch(e){return json(400,{error:/^[A-Z0-9_]+$/.test(e.message)?e.message:'INVALID_INPUT_OR_LOCAL_IO'});}
 });
 server.requestTimeout=30000;server.headersTimeout=10000;await new Promise((ok,no)=>{server.once('error',no);server.listen(0,'127.0.0.1',ok)});origin='http://127.0.0.1:'+server.address().port;return {server,url:origin+base};
}
if(process.argv[1]&&resolve(process.argv[1])===fileURLToPath(import.meta.url))try{
 const [source,probe,output,resume,...rest]=process.argv.slice(2);if(!source||!probe||!output||rest.length)throw Error('INVALID_USAGE');
 const {url}=await startReview({prepared:read(source),probe:read(probe),expected:read(new URL('./target_contract.json',import.meta.url)),output,resume:resume?read(resume):undefined});console.log('PRIVATE LOCAL REVIEW — open in your browser; Ctrl+C to stop. Do not share URL.\n'+url);
}catch(e){console.error('REVIEW_UI_STOP:',/^[A-Z0-9_]+$/.test(e.message)?e.message:'LOCAL_IO_OR_INVALID_INPUT');process.exitCode=1;}
