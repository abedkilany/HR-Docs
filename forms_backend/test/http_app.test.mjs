import test from 'node:test';
import assert from 'node:assert/strict';
import { createHmac } from 'node:crypto';
import { createFormsHandler } from '../src/http_app.mjs';
import { id } from '../src/domain.mjs';

test('Worker handler serves public and authenticated staff APIs without an HTTP server', async () => {
  const formId = id(), versionId = id(), principal = 'owner@example.invalid'; let seenActor = '';
  const publication = { form_id: formId, version_id: versionId, active: true, form: { id: formId, title_en: 'Test', title_ar: 'اختبار', questions: [] } };
  const service = { async list() { return [{ form_id: formId, form: publication.form, active: true, version_id: versionId }]; }, async getPublic() { return publication; }, async submit() { return { id: id(), reference: 'HR-TEST', submitted_at: '2026-01-01T00:00:00.000Z' }; }, async saveDraft(form, actor) { seenActor = actor; return form; }, async inbox() { return []; } };
  const secret = 'a synthetic worker signing secret with enough entropy';
  const handler = createFormsHandler({ service, secret, origin: 'https://hr-test.example.invalid', now: () => 1_900_000_000 });
  const listed = await handler(new Request(`https://hr-test.example.invalid/api/public/forms`));
  assert.equal(listed.status, 200); assert.equal((await listed.json()).items[0].id, formId);
  const body = JSON.stringify({ form: publication.form }), timestamp = '1900000000', path = '/api/staff/forms';
  const signature = createHmac('sha256', secret).update(`${timestamp}\nPOST\n${path}\n${principal}\n${body}`).digest('hex');
  const saved = await handler(new Request(`https://hr-test.example.invalid${path}`, { method: 'POST', headers: { 'content-type': 'application/json', 'x-hr-timestamp': timestamp, 'x-hr-principal': principal, 'x-hr-signature': signature }, body }));
  assert.equal(saved.status, 201); assert.equal(seenActor, principal);
});

test('Worker handler rejects invalid origin and unsigned staff calls', async () => {
  const handler = createFormsHandler({ service: { async list() { return []; } }, origin: 'https://hr-test.example.invalid' });
  const cross = await handler(new Request('https://hr-test.example.invalid/api/public/forms', { headers: { Origin: 'https://attacker.example' } }));
  assert.equal(cross.status, 403);
  const staff = await handler(new Request('https://hr-test.example.invalid/api/staff/forms'));
  assert.equal(staff.status, 401);
});
