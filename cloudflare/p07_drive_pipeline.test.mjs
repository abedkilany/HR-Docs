import test from 'node:test';
import assert from 'node:assert/strict';
import {createHash} from 'node:crypto';
import {drivePipelineApi,driveRunnerScript,validPdf} from './p07_drive_pipeline.mjs';

const origin='https://ali-baba-hr-v050-dev.alibabasupermarket13.workers.dev';
const folder='p07Folder',account='ownerAccount',actor={user_id:'owner',role:'owner'};
const hash=(algorithm,b)=>createHash(algorithm).update(b).digest('hex');
const approvalPlan='5052672757c5cc425ac60096dd55a97f6c94a6c045d54e8515e881c3b389a8df';
const drivePlan='1d162f93e05dbe3e134cdc9ab3c244010080c44da823ab0d796e9a3f1dcd0975';

function setup({corrupt=false,interruptOnce=false}={}){
 const bytes=new TextEncoder().encode('Synthetic applicant attachment');
 const source={id:'source_file_01',mimeType:'application/pdf',size:String(bytes.length),md5Checksum:hash('md5',bytes),version:'3',trashed:false,capabilities:{canDownload:true}};
 const fileKey='a'.repeat(64);
 const row={file_key:fileKey,source_id:source.id,record_id:'b'.repeat(64),kind:'copy',source_mime:source.mimeType,expected_bytes:bytes.length,expected_sha256:hash('sha256',corrupt?new Uint8Array([1,2,3]):bytes),expected_md5:source.md5Checksum,source_version:'3',state:'pending',destination_id:null};
 const state={row,run:{plan_sha256:drivePlan,folder_id:folder,state:'running'},lease:null,uploaded:false,uploadCount:0,activationCount:0,reservationCount:0,interruptOnce};
 const DB={prepare(sql){let args=[];const stmt={bind(...a){args=a;return stmt},async first(){
   if(sql.includes('SELECT plan_sha256,folder_id,state FROM p07_drive_run'))return {...state.run};
   if(sql.includes('FROM hr_audit_events'))return {detail_json:JSON.stringify({account,plan:approvalPlan}),actor_user_id:'owner'};
   if(sql.includes('FROM p07_activation_state'))return {activated:464,historical_only:10,linked_files:1};
   if(sql.includes('FROM p07_drive_plan WHERE file_key='))return {destination_id:state.row.destination_id};
   if(sql.includes('SELECT * FROM p07_drive_plan WHERE state IN'))return ['pending','reserved'].includes(state.row.state)?{...state.row}:null;
   if(sql.startsWith('SELECT COUNT(*) total')){const s=state.row.state;return {total:1,verified:Number(s==='verified'),blocked:Number(s==='blocked'),archive_only:0,pending:Number(['pending','reserved'].includes(s))}}
   throw Error('unexpected first '+sql);
  },async run(){
   if(sql.includes('UPDATE p07_drive_run SET lease_token=?')){if(state.lease)return {meta:{changes:0}};state.lease=args[0];return {meta:{changes:1}}}
   if(sql.includes("UPDATE p07_drive_plan SET state='reserved'")){state.row.state='reserved';state.row.destination_id=args[0];return {meta:{changes:1}}}
   if(sql.includes("UPDATE p07_drive_plan SET state='verified'")){state.row.state='verified';state.row.verified_bytes=args[0];state.row.verified_sha256=args[1];return {meta:{changes:1}}}
   if(sql.includes("UPDATE p07_drive_plan SET state='blocked'")){state.row.state='blocked';state.row.error_code=args[0];return {meta:{changes:1}}}
   if(sql.includes("UPDATE p07_drive_run SET state='complete'")){state.run.state='complete';state.lease=null;return {meta:{changes:1}}}
   if(sql.includes("UPDATE p07_drive_run SET state='blocked'")){state.run.state='blocked';state.lease=null;return {meta:{changes:1}}}
   if(sql.includes('SET lease_token=NULL')){state.lease=null;return {meta:{changes:1}}}
   throw Error('unexpected run '+sql);
  }};return stmt}};
 const destMeta=id=>({id,name:'p07-file.pdf',mimeType:'application/pdf',size:String(bytes.length),md5Checksum:source.md5Checksum,parents:[folder],owners:[{permissionId:account}],trashed:false,appProperties:{ali_baba_hr_v050:'p07-v1',p07_file_key:fileKey}});
 const fetchImpl=async(url)=>{const u=new URL(url),path=u.pathname;
  if(path.endsWith('/files/generateIds')){state.reservationCount++;return Response.json({ids:['destination_id_1234']})}
  if(path.endsWith('/files/source_file_01')&&u.searchParams.has('alt')){if(state.interruptOnce){state.interruptOnce=false;throw Error('Synthetic interrupted download')}return new Response(bytes)}
  if(path.endsWith('/files/source_file_01'))return Response.json(source);
  if(path.endsWith('/files/destination_id_1234')&&u.searchParams.has('alt'))return new Response(bytes);
  if(path.endsWith('/files/destination_id_1234'))return state.uploaded?Response.json(destMeta('destination_id_1234')):new Response(null,{status:404});
  if(path==='/upload/drive/v3/files'){state.uploaded=true;state.uploadCount++;return Response.json(destMeta('destination_id_1234'))}
  throw Error('unexpected drive URL '+url);
 };
 const env={DB},deps={authenticate:async()=>actor,getToken:async()=> 'private-token',context:async()=>({approved:true,folder,account}),activate:async()=>{state.activationCount++;return {activated:464,historical_only:10,linked_files:1}},fetchImpl};
 const call=req=>drivePipelineApi(req,env,deps);
 return {call,state,fetchImpl};
}

function request(){return new Request(origin+'/staff/p07/drive/run',{method:'POST',headers:{Origin:origin,'Content-Type':'application/x-www-form-urlencoded'},body:'run=continue'})}

test('Drive upload reserves one ID, verifies destination bytes, activates once, and replay does not duplicate',async()=>{const f=setup(),r=await f.call(request());assert.equal(r.status,200,await r.clone().text());const b=await r.json();assert.equal(b.state,'complete');assert.equal(b.verified,1);assert.equal(b.activated,464);assert.equal(f.state.uploadCount,1);assert.equal(f.state.activationCount,1);const again=await f.call(request());assert.equal(again.status,200);assert.equal(f.state.uploadCount,1);assert.equal(f.state.activationCount,1)});
test('bad source checksum is isolated as a blocked file and does not hold the run open',async()=>{const f=setup({corrupt:true}),r=await f.call(request());assert.equal(r.status,200,await r.clone().text());const b=await r.json();assert.equal(b.state,'complete');assert.equal(b.blocked,1);assert.equal(f.state.uploadCount,0)});
test('interrupted source download resumes against the same reserved destination ID',async()=>{const f=setup({interruptOnce:true}),first=await f.call(request()),a=await first.json();assert.equal(first.status,200);assert.equal(a.state,'running');assert.equal(a.pending,1);assert.equal(f.state.reservationCount,1);const second=await f.call(request()),b=await second.json();assert.equal(second.status,200);assert.equal(b.state,'complete');assert.equal(b.verified,1);assert.equal(f.state.reservationCount,1);assert.equal(f.state.uploadCount,1);assert.equal(f.state.activationCount,1)});
test('PDF content screening and runner script are bounded and owner-only',async()=>{const pdf=new TextEncoder().encode('%PDF-1.7\n'+'.'.repeat(300)+'\n%%EOF\n');assert.equal(validPdf(pdf),true);assert.equal(validPdf(new TextEncoder().encode('not a pdf')),false);const js=await driveRunnerScript(new Request(origin+'/staff/p07/drive/runner.js'),{}, {authenticate:async()=>actor});assert.equal(js.status,200);assert.match(js.headers.get('content-security-policy'),/script-src 'self'/);assert.equal((await driveRunnerScript(new Request(origin+'/staff/p07/drive/runner.js'),{}, {authenticate:async()=>null})).status,401)});
