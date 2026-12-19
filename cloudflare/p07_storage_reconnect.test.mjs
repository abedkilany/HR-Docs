import test from 'node:test';
import assert from 'node:assert/strict';
import {beginP07StorageReconnect} from './p05_backend.mjs';
import {driveApprovalApi,drivePrepareApi,driveContext} from './p07_drive_approval.mjs';

const ORIGIN='https://ali-baba-hr-v050-dev.alibabasupermarket13.workers.dev';
const PLAN='5052672757c5cc425ac60096dd55a97f6c94a6c045d54e8515e881c3b389a8df';
const actor={user_id:'owner-user',token_hash:'a'.repeat(64),role:'owner'};
const oauthEnv={GOOGLE_CLIENT_ID:'client-id',GOOGLE_CLIENT_SECRET:'client-secret',P01_ADMIN_KEY:'1'.repeat(64),P01_TOKEN_KEY:'2'.repeat(64)};

function reconnectDb(state='awaiting_owner'){
 let batches=0;
 return {get batches(){return batches},prepare(sql){let args=[];return {sql,bind(...values){args=values;return this},async first(){if(sql.includes('SELECT state,folder_id FROM p07_drive_run'))return {state,folder_id:null};if(sql.includes("SELECT id FROM hr_audit_events"))return null;throw Error('unexpected query')},args}},async batch(statements){batches++;return statements}};
}

test('owner Drive reconnect forces account selection and is blocked after P07 starts',async()=>{
 const db=reconnectDb(),env={...oauthEnv,DB:db};
 const request=new Request(ORIGIN+'/staff/p07/drive/reconnect',{method:'POST',headers:{Origin:ORIGIN}});
 const response=await beginP07StorageReconnect(request,env,{authenticate:async()=>actor});
 assert.equal(response.status,303);
 const location=new URL(response.headers.get('Location'));
 assert.equal(location.origin,'https://accounts.google.com');
 assert.equal(location.searchParams.get('prompt'),'select_account consent');
 assert.equal(location.searchParams.get('scope'),'https://www.googleapis.com/auth/drive.file');
 assert.equal(db.batches,1);
 assert.match(response.headers.get('set-cookie'),/__Host-p01return=/);

 const runningDb=reconnectDb('running');
 const blocked=await beginP07StorageReconnect(request,{...oauthEnv,DB:runningDb},{authenticate:async()=>actor});
 assert.equal(blocked.status,409);
 assert.equal((await blocked.json()).error,'P07_ALREADY_STARTED');
 assert.equal(runningDb.batches,0);

 const deniedDb=reconnectDb(),denied=await beginP07StorageReconnect(request,{...oauthEnv,DB:deniedDb},{authenticate:async()=>({...actor,role:'hr'})});
 assert.equal(denied.status,403);
 assert.equal(deniedDb.batches,0);
 const badOrigin=await beginP07StorageReconnect(new Request(ORIGIN+'/staff/p07/drive/reconnect',{method:'POST',headers:{Origin:'https://attacker.invalid'}}),{...oauthEnv,DB:deniedDb},{authenticate:async()=>actor});
 assert.equal(badOrigin.status,403);
 assert.equal(deniedDb.batches,0);
});

function storageHarness(){
 const rows=new Map([['root-v1','old-account-root']]);
 const db={prepare(sql){let args=[];return {bind(...values){args=values;return this},async first(){
  if(sql.includes('p07_trial_release'))return {files:414,verified:405,blocked:9};
  if(sql.includes('count(*) AS n'))return {n:347,total:5_000_000};
  if(sql.includes('SELECT drive_id FROM hr_attachment_folders')){const id=rows.get(args[0]);return id?{drive_id:id}:null}
  if(sql.includes("SELECT detail_json FROM hr_audit_events"))return null;
  if(sql.includes('SELECT state,folder_id FROM p07_drive_run'))return {state:'awaiting_owner',folder_id:null};
  if(sql.includes('SELECT id FROM hr_audit_events'))return null;
  throw Error('unexpected query: '+sql)
 },async run(){return {meta:{changes:1}}}}},async batch(){return []}};
 return {db,rows};
}

function driveFetch(account='new-account',email='owner@company.example'){
 return async url=>{
  const u=new URL(url);
  if(u.pathname.endsWith('/about'))return Response.json({user:{permissionId:account,emailAddress:email},storageQuota:{limit:'100000000',usage:'1000'}});
  if(u.pathname.endsWith('/files/old-account-root'))return new Response(null,{status:404});
  if(u.pathname.endsWith('/files/new-account-root'))return Response.json({id:'new-account-root',mimeType:'application/vnd.google-apps.folder',parents:[],owners:[{permissionId:account}],trashed:false,appProperties:{ali_baba_hr_v050:'p07-root-v1-'+account},capabilities:{canAddChildren:true}});
  if(u.pathname.endsWith('/files/new-account-root/permissions'))return Response.json({permissions:[{id:account,type:'user',role:'owner'}]});
  throw Error('unexpected Drive request '+u.pathname);
 };
}

test('wrong account root remains untouched and page offers account-specific empty root setup',async()=>{
 const {db,rows}=storageHarness(),fetchImpl=driveFetch();
 const x=await driveContext({DB:db},'private-token',fetchImpl);
 assert.equal(x.email,'owner@company.example');
 assert.equal(x.root,null);
 assert.equal(rows.get('root-v1'),'old-account-root');
 const response=await driveApprovalApi(new Request(ORIGIN+'/staff/p07/drive'),{DB:db},{fetchImpl,authenticate:async()=>actor,getToken:async()=>'private-token'});
 const html=await response.text();
 assert.match(html,/owner@company\.example/);
 assert.match(html,/staff\/p07\/drive\/reconnect/);
 assert.match(html,/staff\/p07\/drive\/prepare/);
 assert.doesNotMatch(html,/اعتماد الحساب والمجلد وبدء P07/);
});

test('empty root setup is explicit, account-scoped, and does not start P07',async()=>{
 const {db,rows}=storageHarness(),fetchImpl=driveFetch();
 const request=new Request(ORIGIN+'/staff/p07/drive/prepare',{method:'POST',headers:{Origin:ORIGIN,'Content-Type':'application/x-www-form-urlencoded'},body:'prepare=yes&plan='+PLAN});
 let createdScope='';
 const response=await drivePrepareApi(request,{DB:db},{fetchImpl,authenticate:async()=>actor,getToken:async()=>'private-token',createFolder:async(_db,_token,scope,parent,owner)=>{createdScope=scope;assert.equal(parent,null);assert.equal(owner.user_id,actor.user_id);rows.set(scope,'new-account-root');return 'new-account-root'}});
 assert.equal(response.status,200);
 assert.equal(createdScope,'p07-root-v1-new-account');
 assert.equal(rows.get('root-v1'),'old-account-root');
 assert.match(await response.text(),/اعتماد الحساب والمجلد وبدء P07/);
});
