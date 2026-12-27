import assert from 'node:assert/strict';
import { randomUUID, createHmac } from 'node:crypto';

const base = process.env.HRTEST_WORKER_URL ?? 'https://ali-baba-hr-forms-hr-test.alibabasupermarket13.workers.dev';
assert.match(base, /^https:\/\/ali-baba-hr-forms-hr-test\.[a-z0-9-]+\.workers\.dev$/i, 'HR-TEST Worker URL required');
const principal = 'HR-TEST synthetic verifier', key = process.env.HRTEST_HMAC;
assert.ok(key, 'HRTEST_HMAC is required');
const spreadsheetId = process.env.HRTEST_SHEET_ID, applicantsFolderId = process.env.HRTEST_APPLICANTS_ID;
assert.ok(spreadsheetId && applicantsFolderId, 'HR-TEST Drive/Sheets IDs are required');

const tokenResponse = await fetch('https://oauth2.googleapis.com/token', { method: 'POST', headers: { 'Content-Type': 'application/x-www-form-urlencoded' }, body: new URLSearchParams({ grant_type: 'refresh_token', client_id: process.env.HRTEST_CLIENT_ID, client_secret: process.env.HRTEST_CLIENT_SECRET, refresh_token: process.env.HRTEST_REFRESH_TOKEN }), redirect: 'manual' });
const token = await tokenResponse.json(); assert.equal(tokenResponse.ok, true); assert.ok(token.access_token);
for (const [tab, expected] of Object.entries({ Forms: ['Form ID', 'Draft JSON'], Versions: ['Form ID', 'Version ID', 'Active', 'Publication JSON'], Requests: ['Request Key', 'Receipt JSON'], Submissions: ['Submission ID', 'Reference', 'Form ID', 'Version ID', 'Submission JSON'] })) {
  const range = encodeURIComponent(`'${tab}'!A1:Z1`);
  const response = await fetch(`https://sheets.googleapis.com/v4/spreadsheets/${spreadsheetId}/values/${range}?valueRenderOption=UNFORMATTED_VALUE`, { headers: { Authorization: `Bearer ${token.access_token}` } });
  const data = await response.json(); assert.equal(response.ok, true, `HR-TEST Sheet tab read failed: ${tab}`); assert.deepEqual(data.values?.[0], expected, `HR-TEST Sheet header mismatch: ${tab}`);
}

async function staff(method, path, value) {
  const body = value === undefined ? '' : JSON.stringify(value), timestamp = String(Math.floor(Date.now() / 1000));
  const signature = createHmac('sha256', key).update(`${timestamp}\n${method}\n${path}\n${principal}\n${body}`).digest('hex');
  const headers = { Origin: base, 'X-HR-Timestamp': timestamp, 'X-HR-Principal': principal, 'X-HR-Signature': signature, Accept: 'application/json' };
  if (method !== 'GET') headers['Content-Type'] = 'application/json';
  const response = await fetch(base + path, { method, headers, ...(method === 'GET' ? {} : { body }) });
  return { status: response.status, data: await response.json() };
}
async function publicRequest(path, value) {
  const response = await fetch(base + path, { method: 'POST', headers: { Origin: base, 'Content-Type': 'application/json' }, body: JSON.stringify(value) });
  return { status: response.status, data: await response.json() };
}
function makeForm(title, type, fieldKey) {
  const questionId = randomUUID();
  return { questionId, form: { id: randomUUID(), title_en: title, title_ar: 'اختبار التوظيف', questions: [{ id: questionId, type, label_en: title, label_ar: 'حقل اختبار', required: true, field_key: fieldKey }] } };
}
function submissionPath(form, version) { return `/api/public/forms/${form.id}/versions/${version}/submit`; }
function attachPayload(form, requestKey) {
  const file = { id: randomUUID(), question_id: form.questionId, name: 'hr-test-cv.pdf', mime: 'application/pdf', data: Buffer.from('%PDF-1.7\nHR-TEST synthetic attachment\n%%EOF').toString('base64') };
  return { file, payload: { request_key: requestKey, language: 'en', answers: { [form.questionId]: { id: file.id } }, files: [file] } };
}

async function main() {
  const first = makeForm('HR-TEST CV intake', 'attachment', 'cv');
  const second = makeForm('HR-TEST department intake', 'text', 'department');
  for (const item of [first, second]) {
    const draft = await staff('POST', '/api/staff/forms', { form: item.form });
    assert.equal(draft.status, 201, `form draft failed: ${draft.data.error ?? draft.status}`);
    const published = await staff('POST', `/api/staff/forms/${item.form.id}/publish`, { active: true });
    assert.equal(published.status, 200, `form publication failed: ${published.data.error ?? published.status}`);
    item.versionId = published.data.publication.version_id;
  }
  const listing = await fetch(base + '/api/public/forms', { headers: { Origin: base } }).then(response => response.json());
  assert.ok(listing.items?.some(item => item.id === first.form.id));
  assert.ok(listing.items?.some(item => item.id === second.form.id));

  const firstKey = randomUUID(), firstData = attachPayload(first, firstKey), firstPath = submissionPath(first.form, first.versionId);
  const accepted = await publicRequest(firstPath, firstData.payload);
  assert.equal(accepted.status, 201, `attachment submission failed: ${accepted.data.error ?? accepted.status}`);
  const replay = await publicRequest(firstPath, firstData.payload);
  assert.equal(replay.status, 201); assert.equal(replay.data.id, accepted.data.id);
  const changed = structuredClone(firstData.payload); changed.answers[first.questionId] = { id: firstData.file.id, changed: true };
  const conflict = await publicRequest(firstPath, changed);
  assert.equal(conflict.status, 409, 'request-key payload conflict must be rejected');

  const concurrentKey = randomUUID(), concurrentPayload = { request_key: concurrentKey, language: 'en', answers: { [second.questionId]: 'synthetic department' }, files: [] }, secondPath = submissionPath(second.form, second.versionId);
  const pair = await Promise.all([publicRequest(secondPath, concurrentPayload), publicRequest(secondPath, concurrentPayload)]);
  if (!pair.some(result => result.status === 201)) console.error('Concurrent statuses:', JSON.stringify(pair.map(result => ({ status: result.status, error: result.data.error }))));
  assert.ok(pair.some(result => result.status === 201));
  assert.ok(pair.every(result => result.status === 201 || result.data.error === 'SUBMISSION_IN_PROGRESS'));
  let concurrentResult = pair.find(result => result.status === 201);
  if (pair.some(result => result.status === 503)) {
    const retry = await publicRequest(secondPath, concurrentPayload);
    assert.equal(retry.status, 201); assert.equal(retry.data.id, concurrentResult.data.id);
  }
  const concurrentReplay = await publicRequest(secondPath, concurrentPayload);
  assert.equal(concurrentReplay.status, 201); assert.equal(concurrentReplay.data.id, concurrentResult.data.id);

  const faultKey = process.env.HRTEST_FAULT_KEY;
  assert.match(faultKey ?? '', /^[0-9a-f-]{36}$/i, 'HRTEST_FAULT_KEY must match the one-shot fault configured on the HR-TEST Worker');
  const recoveryData = attachPayload(first, faultKey);
  recoveryData.file.name = 'hr-test-recovery.pdf';
  const partial = await publicRequest(firstPath, recoveryData.payload);
  assert.equal(partial.status, 503); assert.equal(partial.data.error, 'TEST_PARTIAL_FAILURE_INJECTED');
  const recovered = await publicRequest(firstPath, recoveryData.payload);
  assert.equal(recovered.status, 201, `partial retry failed: ${recovered.data.error ?? recovered.status}`);

  const inbox = await staff('GET', '/api/staff/inbox');
  assert.equal(inbox.status, 200);
  assert.equal(inbox.data.items?.filter(item => [accepted.data.id, concurrentResult.data.id, recovered.data.id].includes(item.id)).length, 3);

  const range = encodeURIComponent("'Submissions'!A:Z"), sheetResponse = await fetch(`https://sheets.googleapis.com/v4/spreadsheets/${spreadsheetId}/values/${range}?valueRenderOption=UNFORMATTED_VALUE`, { headers: { Authorization: `Bearer ${token.access_token}` } });
  const sheet = await sheetResponse.json(); assert.equal(sheetResponse.ok, true);
  const rows = sheet.values ?? [];
  function readRecord(id) {
    const matches = rows.slice(1).filter(row => row[0] === id); assert.equal(matches.length, 1, 'one matching Sheets submission row required'); return JSON.parse(matches[0][4]);
  }
  const firstRecord = readRecord(accepted.data.id), recoveredRecord = readRecord(recovered.data.id);
  assert.equal(firstRecord.attachments.length, 1); assert.equal(recoveredRecord.attachments.length, 1);
  async function driveFile(id) {
    const response = await fetch(`https://www.googleapis.com/drive/v3/files/${id}?fields=id,mimeType,parents,appProperties`, { headers: { Authorization: `Bearer ${token.access_token}` } });
    const value = await response.json(); assert.equal(response.ok, true); return value;
  }
  for (const record of [firstRecord, recoveredRecord]) {
    const folder = await driveFile(record.applicant_folder_id);
    assert.ok(folder.parents?.includes(applicantsFolderId));
    const file = await driveFile(record.attachments[0].id);
    assert.ok(file.parents?.includes(folder.id)); assert.equal(file.mimeType, 'application/pdf');
  }
  for (const result of [accepted, concurrentResult, recovered]) assert.equal(rows.slice(1).filter(row => row[0] === result.data.id).length, 1);

  console.log(JSON.stringify({ worker: 'HR-TEST', google_oauth: 'PASS', independent_forms: 'PASS', drive_attachment_parent: 'PASS', sheets_readback: 'PASS', sequential_idempotency: 'PASS', concurrent_idempotency: 'PASS', partial_failure_recovery: 'PASS', inbox_visibility: 'PASS', synthetic_submission_rows: rows.length - 1 }));
}

main().catch(error => { console.error('HR-TEST integration failed:', error.message); process.exitCode = 1; });
