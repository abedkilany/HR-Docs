import test from 'node:test';
import assert from 'node:assert/strict';
import { createHmac } from 'node:crypto';
import { createApp } from '../src/server.mjs';
import { id } from '../src/domain.mjs';

function fixture() {
  const drafts = new Map(), versions = new Map();
  const store = { async listForms() { return [...drafts.values()].map(form => ({ form_id: form.id, form, active: false })); }, async getDraft(key) { return drafts.get(key) ?? null; }, async saveDraft(form) { drafts.set(form.id, form); }, async publish(pub) { versions.set(pub.version_id, pub); }, async getPublication(key) { return [...versions.values()].find(p => p.form_id === key && p.active) ?? null; }, async getVersion(key, version) { return versions.get(version) ?? null; }, async findRequest() { return null; }, async reserveRequest() {}, async completeRequest() {}, async findOrCreateApplicantFolder() { return { id: id() }; }, async upload() { return { id: id() }; }, async saveSubmission() {}, async listSubmissions() { return []; } }; return store;
}
test('health endpoint is public and staff endpoints require signed identity', async t => {
  const secret = 'unit-test-secret'; const server = createApp({ store: fixture(), secret }); await new Promise(resolve => server.listen(0, '127.0.0.1', resolve)); t.after(() => server.close());
  const base = `http://127.0.0.1:${server.address().port}`; assert.deepEqual(await (await fetch(`${base}/healthz`)).json(), { status: 'PASS' });
  const rejected = await fetch(`${base}/api/staff/forms`); assert.equal(rejected.status, 401); assert.equal((await rejected.json()).error, 'STAFF_AUTH_REQUIRED');
  const form = { id: id(), title_en: 'Recruitment', title_ar: 'توظيف', questions: [] }, body = JSON.stringify({ form }), timestamp = String(Math.floor(Date.now() / 1000)), method = 'POST', path = '/api/staff/forms', principal = 'hr@example.invalid';
  const signature = createHmac('sha256', secret).update(`${timestamp}\n${method}\n${path}\n${principal}\n${body}`).digest('hex');
  const accepted = await fetch(`${base}${path}`, { method, headers: { 'content-type': 'application/json', 'x-hr-timestamp': timestamp, 'x-hr-principal': principal, 'x-hr-signature': signature }, body }); assert.equal(accepted.status, 201); assert.equal((await accepted.json()).form.id, form.id);
});
