import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';
import { DatabaseSync } from 'node:sqlite';
import { D1RequestCoordinator } from '../src/d1_coordinator.mjs';
import { FormService, HttpError, id } from '../src/domain.mjs';

class LocalD1 {
  constructor(schema) { this.db = new DatabaseSync(':memory:'); this.db.exec(schema); }
  prepare(sql) {
    const database = this.db; let params = [];
    return {
      bind(...values) { params = values; return this; },
      async run() { const result = database.prepare(sql).run(...params); return { meta: { changes: Number(result.changes) } }; },
      async first() { return database.prepare(sql).get(...params) ?? null; },
    };
  }
  close() { this.db.close(); }
}

async function fixture(options = {}) {
  const schema = await readFile(new URL('../../v0.4.3/cloudflare/forms_schema.sql', import.meta.url), 'utf8');
  const database = new LocalD1(schema);
  return { database, coordinator: new D1RequestCoordinator(database, options) };
}
const candidate = fingerprint => ({ fingerprint, state: 'pending', submission_id: id(), reference: 'HR-TEST-REF', submitted_at: new Date(0).toISOString() });

test('D1 serializes concurrent retries and returns one completed receipt', async t => {
  const { database, coordinator } = await fixture(); t.after(() => database.close());
  const key = id(), fingerprint = 'a'.repeat(64); let release, entered;
  const waiting = new Promise(resolve => { release = resolve; }), started = new Promise(resolve => { entered = resolve; }); let calls = 0;
  const first = coordinator.run(key, fingerprint, () => candidate(fingerprint), async record => { calls++; entered(); await waiting; return { id: record.submission_id, reference: record.reference, submitted_at: record.submitted_at }; });
  await started;
  await assert.rejects(coordinator.run(key, fingerprint, () => candidate(fingerprint), async () => { calls++; }), error => error instanceof HttpError && error.code === 'SUBMISSION_IN_PROGRESS');
  release(); const result = await first;
  assert.equal(calls, 1);
  assert.deepEqual(await coordinator.run(key, fingerprint, () => candidate(fingerprint), async () => assert.fail('completed work must not repeat')), result);
});

test('D1 rejects request-key reuse with a different payload fingerprint', async t => {
  const { database, coordinator } = await fixture(); t.after(() => database.close());
  const key = id(), fingerprint = 'b'.repeat(64);
  await coordinator.run(key, fingerprint, () => candidate(fingerprint), async r => ({ id: r.submission_id, reference: r.reference, submitted_at: r.submitted_at }));
  await assert.rejects(coordinator.run(key, 'c'.repeat(64), () => candidate('c'.repeat(64)), async () => null), error => error instanceof HttpError && error.status === 409);
});

test('D1 retry resumes after a partial external write and persists only a technical receipt', async t => {
  let now = 1_000; const { database, coordinator } = await fixture({ now: () => now, leaseMs: 50 }); t.after(() => database.close());
  const key = id(), fingerprint = 'd'.repeat(64), driveFiles = new Set(); let failAfterUpload = true, sheetsRows = 0;
  const work = async record => {
    driveFiles.add(`${record.submission_id}:cv`);
    if (failAfterUpload) { failAfterUpload = false; throw new Error('synthetic failure after Drive upload'); }
    if (!sheetsRows) sheetsRows++;
    return { id: record.submission_id, reference: record.reference, submitted_at: record.submitted_at };
  };
  await assert.rejects(coordinator.run(key, fingerprint, () => candidate(fingerprint), work), /synthetic failure/);
  now += 1;
  const result = await coordinator.run(key, fingerprint, () => candidate(fingerprint), work);
  assert.equal(driveFiles.size, 1); assert.equal(sheetsRows, 1);
  assert.equal((await coordinator.run(key, fingerprint, () => candidate(fingerprint), work)).id, result.id);
  const row = await database.prepare('SELECT * FROM form_request_coordination WHERE request_key = ?').bind(key).first();
  assert.deepEqual(Object.keys(row).sort(), ['fingerprint', 'lease_token', 'lease_until', 'reference', 'request_key', 'result_json', 'state', 'submission_id', 'submitted_at', 'updated_at'].sort());
  assert.equal(row.state, 'complete'); assert.equal(row.lease_token, null); assert.equal(row.result_json.includes('applicant'), false);
});

test('expired D1 lease can be recovered after an interrupted worker', async t => {
  let now = 10_000; const { database, coordinator } = await fixture({ now: () => now, leaseMs: 5 }); t.after(() => database.close());
  const key = id(), fingerprint = 'e'.repeat(64), first = candidate(fingerprint);
  await database.prepare(`INSERT INTO form_request_coordination (request_key,fingerprint,submission_id,reference,submitted_at,state,lease_token,lease_until,updated_at) VALUES (?,?,?,?,?,'pending','lost-worker',?,?)`).bind(key, fingerprint, first.submission_id, first.reference, first.submitted_at, now + 5, now).run();
  now += 6;
  const result = await coordinator.run(key, fingerprint, () => candidate(fingerprint), async record => ({ id: record.submission_id, reference: record.reference, submitted_at: record.submitted_at }));
  assert.equal(result.id, first.submission_id);
});

test('FormService resumes after Drive upload when the Sheets submission write fails', async t => {
  const { database, coordinator } = await fixture(); t.after(() => database.close());
  const forms = new Map(), versions = new Map(), requests = new Map(), folders = new Map(), files = new Map(), submissions = new Map();
  let failSheetWrite = true;
  const store = {
    async listForms() { return []; }, async getDraft(key) { return forms.get(key) ?? null; }, async saveDraft(value) { forms.set(value.id, structuredClone(value)); },
    async publish(value) { versions.set(value.version_id, structuredClone(value)); }, async getPublication(key) { return [...versions.values()].find(x => x.form_id === key && x.active) ?? null; }, async getVersion(formId, versionId) { const value = versions.get(versionId); return value?.form_id === formId ? value : null; },
    async findRequest(key) { return requests.get(key) ?? null; }, async reserveRequest(key, value) { if (!requests.has(key)) requests.set(key, structuredClone(value)); }, async updatePendingRequest(key, value) { requests.set(key, structuredClone(value)); }, async completeRequest(key, value) { requests.set(key, structuredClone(value)); },
    async findOrCreateApplicantFolder(submission, key) { if (!folders.has(key)) folders.set(key, { id: `folder-${submission.id}` }); return folders.get(key); },
    async upload(folder, file, index) { const key = `${folder.id}:${index}`; if (!files.has(key)) files.set(key, { id: `drive-${file.id}`, name: file.name }); return files.get(key); },
    async saveSubmission(value) { if (failSheetWrite) { failSheetWrite = false; throw new Error('synthetic Google Sheets outage'); } submissions.set(value.id, structuredClone(value)); },
    async listSubmissions() { return [...submissions.values()]; },
  };
  const service = new FormService(store, { requestCoordinator: coordinator }), questionId = id(), form = { id: id(), title_en: 'CV', title_ar: 'سيرة', questions: [{ id: questionId, type: 'attachment', label_en: 'CV', label_ar: 'السيرة الذاتية', required: true }] };
  await service.saveDraft(form, 'owner'); const publication = await service.publish(form.id, true, 'owner');
  const uploadId = id(), requestKey = id(), payload = { request_key: requestKey, language: 'en', answers: { [questionId]: { id: uploadId } }, files: [{ id: uploadId, question_id: questionId, name: 'cv.pdf', mime: 'application/pdf', data: Buffer.from('%PDF-1.7\n%%EOF').toString('base64') }] };
  await assert.rejects(service.submit(form.id, publication.version_id, payload), /synthetic Google Sheets outage/);
  const result = await service.submit(form.id, publication.version_id, payload);
  assert.equal(folders.size, 1); assert.equal(files.size, 1); assert.equal(submissions.size, 1);
  assert.equal((await service.submit(form.id, publication.version_id, payload)).id, result.id);
});
