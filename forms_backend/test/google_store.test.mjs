import test from 'node:test';
import assert from 'node:assert/strict';
import { GoogleWorkspaceStore } from '../src/google_store.mjs';

test('OAuth refresh tokens are coalesced, reused until expiry, then refreshed', async () => {
  let now = 1_000_000, calls = 0;
  const store = new GoogleWorkspaceStore({ clientId: 'id', clientSecret: 'secret', refreshToken: 'refresh', rootFolderId: 'root', spreadsheetId: 'sheet', now: () => now, fetchImpl: async (url, init) => {
    assert.equal(String(url), 'https://oauth2.googleapis.com/token');
    const params = new URLSearchParams(init.body); assert.equal(params.get('grant_type'), 'refresh_token'); assert.equal(params.get('refresh_token'), 'refresh');
    calls++; await new Promise(resolve => setTimeout(resolve, 5));
    return Response.json({ access_token: `access-${calls}`, expires_in: 3600 });
  } });
  const [a, b, c] = await Promise.all([store.accessToken(), store.accessToken(), store.accessToken()]);
  assert.deepEqual([a,b,c], ['access-1','access-1','access-1']); assert.equal(calls, 1);
  now += 3_600_000; assert.equal(await store.accessToken(), 'access-2'); assert.equal(calls, 2);
});

test('Applicant folder lookup and concurrent retry create one folder under Applicants', async () => {
  let created = 0, saved = null;
  const store = new GoogleWorkspaceStore({ clientId:'id', clientSecret:'secret', refreshToken:'refresh', rootFolderId:'applicants-root', spreadsheetId:'db', fetchImpl: async (input, init={}) => {
    const url = new URL(input);
    if (url.hostname === 'oauth2.googleapis.com') return Response.json({access_token:'token',expires_in:3600});
    if (url.pathname === '/drive/v3/files' && init.method === 'POST') { created++; const value=JSON.parse(init.body); saved={id:'folder-stable',name:value.name,mimeType:value.mimeType,parents:value.parents,appProperties:value.appProperties}; return Response.json(saved); }
    assert.equal(url.pathname, '/drive/v3/files'); const q=url.searchParams.get('q'); assert.match(q, /'applicants-root' in parents/); assert.match(q, /key='requestKey' and value='request-1'/); return Response.json({files:saved?[saved]:[]});
  }});
  const submission={id:'submission-1',reference:'HR-2026-ABC'};
  const [first, second]=await Promise.all([store.findOrCreateApplicantFolder(submission,'request-1'),store.findOrCreateApplicantFolder(submission,'request-1')]);
  assert.equal(first.id,'folder-stable'); assert.equal(second.id,'folder-stable'); assert.equal(created,1); assert.deepEqual(saved.parents,['applicants-root']);
});

test('Drive upload writes into the applicant folder and finds its content key on retry', async () => {
  let uploaded=0, saved=null;
  const store=new GoogleWorkspaceStore({clientId:'id',clientSecret:'secret',refreshToken:'refresh',rootFolderId:'applicants-root',spreadsheetId:'db',fetchImpl:async(input,init={})=>{
    const url=new URL(input); if(url.hostname==='oauth2.googleapis.com')return Response.json({access_token:'token',expires_in:3600});
    if(url.hostname==='www.googleapis.com'&&url.pathname.startsWith('/upload/')){uploaded++;const body=Buffer.from(init.body);const metadata=body.toString().match(/\r\n\r\n(\{[^\r]+\})\r\n--hrforms/);assert.ok(metadata);const value=JSON.parse(metadata[1]);saved={id:'drive-file',name:value.name,mimeType:value.mimeType,size:'16',parents:value.parents,appProperties:value.appProperties};return Response.json(saved);}
    const q=url.searchParams.get('q');assert.match(q, /'applicant-folder' in parents/);return Response.json({files:saved?[saved]:[]});
  }});
  const file={name:'cv.pdf',mime:'application/pdf',bytes:Buffer.from('%PDF-1.7\n')},folder={id:'applicant-folder'};
  const first=await store.upload(folder,file,0),again=await store.upload(folder,file,0);
  assert.equal(first.id,'drive-file');assert.equal(again.id,'drive-file');assert.equal(uploaded,1);assert.deepEqual(saved.parents,['applicant-folder']);
});

test('publication changes replace the active pointer and append a version in one Sheets batch', async () => {
  let rows=[['Form ID','Version ID','Active','Publication JSON']], batches=0;
  const store=new GoogleWorkspaceStore({clientId:'id',clientSecret:'secret',refreshToken:'refresh',rootFolderId:'root',spreadsheetId:'db',fetchImpl:async(input,init={})=>{
    const url=new URL(input);if(url.hostname==='oauth2.googleapis.com')return Response.json({access_token:'token',expires_in:3600});
    if(url.pathname.endsWith('/values:batchUpdate')){batches++;const req=JSON.parse(init.body);assert.equal(req.data.length,2);for(const part of req.data){const match=part.range.match(/A(\d+):D(\d+)/);assert.ok(match);rows[Number(match[1])-1]=part.values[0];}return Response.json({totalUpdatedCells:8});}
    assert.match(decodeURIComponent(url.pathname),/Versions/);return Response.json({values:rows});
  }});
  const old={form_id:'f',version_id:'v1',active:true,form:{id:'f',questions:[]}},next={form_id:'f',version_id:'v2',active:true,form:{id:'f',questions:[]}};
  rows.push(['f','v1','true',JSON.stringify(old)]);await store.publish(next);
  assert.equal(batches,1);assert.equal(rows[1][2],'false');assert.equal(JSON.parse(rows[1][3]).active,false);assert.equal(rows[2][1],'v2');assert.equal(rows.filter(r=>r[2]==='true').length,1);
});

test('large bilingual draft JSON is compressed below the Sheets cell limit and verified after write', async () => {
  const rows = [['Form ID','Draft JSON']];
  const store = new GoogleWorkspaceStore({clientId:'id',clientSecret:'secret',refreshToken:'refresh',rootFolderId:'root',spreadsheetId:'db',fetchImpl:async(input,init={})=>{
    const url=new URL(input);
    if(url.hostname==='oauth2.googleapis.com')return Response.json({access_token:'token',expires_in:3600});
    if(url.pathname.includes(':append')){
      const value=JSON.parse(init.body).values[0];
      assert.ok(value[1].length < 50_000);
      rows.push(value);
      return Response.json({updates:{updatedRows:1}});
    }
    return Response.json({values:rows});
  }});
  const form={id:'large-form',title_en:'Ali Baba Job Application',title_ar:'طلب توظيف علي بابا',questions:Array.from({length:114},(_,index)=>({id:`q-${index}`,title_en:`Question ${index} `+'x'.repeat(500),title_ar:`سؤال ${index} `+'ع'.repeat(250),required:true}))};
  assert.ok(JSON.stringify(form).length > 50_000);
  await store.saveDraft(form);
  assert.equal(rows.length,2);
  assert.ok(String(rows[1][1]).startsWith('gzip:'));
  assert.deepEqual(await store.getDraft(form.id),form);
});

test('pausing and resuming a form updates only its existing publication row', async () => {
  const original={form_id:'f',version_id:'v1',active:true,published_at:'2026-01-01T00:00:00.000Z',form:{id:'f',title_en:'Published snapshot',questions:[]}};
  const rows=[['Form ID','Version ID','Active','Publication JSON'],['f','v1','true',JSON.stringify(original)]];
  const writes=[];
  const store=new GoogleWorkspaceStore({clientId:'id',clientSecret:'secret',refreshToken:'refresh',rootFolderId:'root',spreadsheetId:'db',fetchImpl:async(input,init={})=>{
    const url=new URL(input); if(url.hostname==='oauth2.googleapis.com')return Response.json({access_token:'token',expires_in:3600});
    if(init.method==='PUT'){const next=JSON.parse(init.body).values[0];writes.push(next);rows[1]=next;return Response.json({updatedRows:1});}
    return Response.json({values:rows});
  }});
  const paused=await store.setPublicationActive('f',false,'owner');
  assert.equal(paused.active,false);assert.equal(paused.form.title_en,'Published snapshot');
  assert.equal(rows.length,2);assert.equal(writes.length,1);assert.equal(rows[1][2],'false');
  const resumed=await store.setPublicationActive('f',true,'owner');
  assert.equal(resumed.active,true);assert.equal(resumed.version_id,'v1');
  assert.equal(rows.length,2);assert.equal(writes.length,2);assert.equal(rows[1][2],'true');
});

test('submission success requires a read-back match from the Google Sheet', async () => {
  let rows=[['Submission ID','Reference','Form ID','Version ID','Submission JSON']],appends=0;
  const store=new GoogleWorkspaceStore({clientId:'id',clientSecret:'secret',refreshToken:'refresh',rootFolderId:'root',spreadsheetId:'db',fetchImpl:async(input,init={})=>{
    const url=new URL(input);if(url.hostname==='oauth2.googleapis.com')return Response.json({access_token:'token',expires_in:3600});
    if(url.pathname.includes(':append')){appends++;rows.push(JSON.parse(init.body).values[0]);return Response.json({updates:{updatedRows:1}});}
    return Response.json({values:rows});
  }});
  const submission={id:'submission-id',reference:'HR-2026-SYNTH',form_id:'form-id',version_id:'version-id',answers:{}};
  await store.saveSubmission(submission);await store.saveSubmission(submission);
  assert.equal(appends,1);assert.equal(rows.length,2);assert.equal(JSON.parse(rows[1][4]).id,submission.id);
});

test('large submission JSON is compressed for Google Sheets and remains idempotent', async () => {
  let rows=[['Submission ID','Reference','Form ID','Version ID','Submission JSON']],appends=0;
  const store=new GoogleWorkspaceStore({clientId:'id',clientSecret:'secret',refreshToken:'refresh',rootFolderId:'root',spreadsheetId:'db',fetchImpl:async(input,init={})=>{
    const url=new URL(input);if(url.hostname==='oauth2.googleapis.com')return Response.json({access_token:'token',expires_in:3600});
    if(url.pathname.includes(':append')){appends++;rows.push(JSON.parse(init.body).values[0]);return Response.json({updates:{updatedRows:1}});}
    return Response.json({values:rows});
  }});
  const submission={id:'submission-large',reference:'HR-2026-LARGE',form_id:'form-id',version_id:'version-id',answers:{long:'x'.repeat(50_100)}};
  await store.saveSubmission(submission);await store.saveSubmission(submission);
  assert.equal(appends,1);assert.match(rows[1][4],/^gzip:/);
  assert.deepEqual(await store.listSubmissions(),[submission]);
});

test('submission write errors never return success', async () => {
  const store=new GoogleWorkspaceStore({clientId:'id',clientSecret:'secret',refreshToken:'refresh',rootFolderId:'root',spreadsheetId:'db',fetchImpl:async(input,init={})=>{
    const url=new URL(input);if(url.hostname==='oauth2.googleapis.com')return Response.json({access_token:'token',expires_in:3600});
    if(url.pathname.includes(':append'))return Response.json({error:{message:'denied'}},{status:403});
    return Response.json({values:[['Submission ID','Reference','Form ID','Version ID','Submission JSON']]});
  }});
  await assert.rejects(store.saveSubmission({id:'s',reference:'HR-S',form_id:'f',version_id:'v'}),e=>e.code==='GOOGLE_STORAGE_UNAVAILABLE');
});

test('startup integrity validation rejects duplicate requests and malformed publication data', async () => {
  const data = {
    Forms: [['Form ID','Draft JSON']],
    Versions: [['Form ID','Version ID','Active','Publication JSON']],
    Requests: [['Request Key','Receipt JSON'], ['request-1','{}'], ['request-1','{}']],
    Submissions: [['Submission ID','Reference','Form ID','Version ID','Submission JSON']],
  };
  const store = new GoogleWorkspaceStore({ clientId:'id', clientSecret:'secret', refreshToken:'refresh', rootFolderId:'root', spreadsheetId:'db', fetchImpl:async input => {
    const url = new URL(input); if (url.hostname === 'oauth2.googleapis.com') return Response.json({access_token:'token',expires_in:3600});
    const tab = decodeURIComponent(url.pathname).match(/'([^']+)'/)?.[1]; return Response.json({values:data[tab]});
  }});
  await assert.rejects(store.validateSchema(), e => e.code === 'DATABASE_REQUEST_RECORD_INVALID');
});

test('startup integrity validation accepts a pending partial submission for idempotent retry', async () => {
  const key='11111111-1111-4111-8111-111111111111', submission='22222222-2222-4222-8222-222222222222';
  const data = {
    Forms: [['Form ID','Draft JSON']],
    Versions: [['Form ID','Version ID','Active','Publication JSON']],
    Requests: [['Request Key','Receipt JSON'], [key, JSON.stringify({fingerprint:'a'.repeat(64),state:'pending',submission_id:submission,reference:'HR-2026-TEST',submitted_at:'2026-12-22T00:00:00.000Z'})]],
    Submissions: [['Submission ID','Reference','Form ID','Version ID','Submission JSON']],
  };
  const store = new GoogleWorkspaceStore({ clientId:'id', clientSecret:'secret', refreshToken:'refresh', rootFolderId:'root', spreadsheetId:'db', fetchImpl:async input => {
    const url = new URL(input); if (url.hostname === 'oauth2.googleapis.com') return Response.json({access_token:'token',expires_in:3600});
    const tab = decodeURIComponent(url.pathname).match(/'([^']+)'/)?.[1]; return Response.json({values:data[tab]});
  }});
  assert.equal(await store.validateSchema(), true);
});

test('startup integrity validation accepts persisted Drive IDs for attachment answers', async () => {
  const formId='11111111-1111-4111-8111-111111111111', versionId='22222222-2222-4222-8222-222222222222', questionId='33333333-3333-4333-8333-333333333333', submissionId='44444444-4444-4444-8444-444444444444', requestKey='55555555-5555-4555-8555-555555555555';
  const form={id:formId,title_en:'CV',title_ar:'السيرة',questions:[{id:questionId,type:'attachment',label_en:'CV',label_ar:'السيرة',required:true,field_key:'cv'}]};
  const publication={form_id:formId,version_id:versionId,active:true,form};
  const file={id:'driveFileABC123',name:'cv.pdf',mime:'application/pdf',question_id:questionId,parents:['driveFolderABC123']};
  const result={id:submissionId,reference:'HR-2026-TEST',submitted_at:'2026-12-27T00:00:00.000Z'};
  const submission={id:submissionId,reference:result.reference,form_id:formId,version_id:versionId,language:'en',form,answers:{[questionId]:file},attachments:[file],applicant_folder_id:'driveFolderABC123',submitted_at:result.submitted_at};
  const receipt={fingerprint:'a'.repeat(64),state:'complete',submission_id:submissionId,reference:result.reference,submitted_at:result.submitted_at,result};
  const data={Forms:[['Form ID','Draft JSON']],Versions:[['Form ID','Version ID','Active','Publication JSON'],[formId,versionId,'true',JSON.stringify(publication)]],Requests:[['Request Key','Receipt JSON'],[requestKey,JSON.stringify(receipt)]],Submissions:[['Submission ID','Reference','Form ID','Version ID','Submission JSON'],[submissionId,result.reference,formId,versionId,JSON.stringify(submission)]]};
  const store=new GoogleWorkspaceStore({clientId:'id',clientSecret:'secret',refreshToken:'refresh',rootFolderId:'root',spreadsheetId:'db',fetchImpl:async input=>{const url=new URL(input);if(url.hostname==='oauth2.googleapis.com')return Response.json({access_token:'token',expires_in:3600});const tab=decodeURIComponent(url.pathname).match(/'([^']+)'/)?.[1];return Response.json({values:data[tab]});}});
  assert.equal(await store.validateSchema(),true);
});
