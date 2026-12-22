import test from 'node:test';
import assert from 'node:assert/strict';
import { FormService, HttpError, id, validateAnswers, validateForm } from '../src/domain.mjs';

class MemoryStore {
  constructor() { this.drafts = new Map(); this.versions = new Map(); this.requests = new Map(); this.submissions = []; this.uploads = []; }
  async listForms() { return [...this.drafts.values()].map(form => ({ form_id: form.id, form })); }
  async getDraft(key) { return this.drafts.get(key) ?? null; }
  async saveDraft(form) { this.drafts.set(form.id, structuredClone(form)); }
  async publish(pub) { for (const [key, value] of this.versions) if (value.form_id === pub.form_id) this.versions.set(key, { ...value, active: false }); this.versions.set(pub.version_id, structuredClone(pub)); }
  async getVersion(formId, versionId) { const row = this.versions.get(versionId); return row?.form_id === formId ? row : null; }
  async getPublication(formId) { return [...this.versions.values()].reverse().find(x => x.form_id === formId && x.active) ?? null; }
  async findRequest(key) { return this.requests.get(key) ?? null; }
  async reserveRequest(key, value) { if (!this.requests.has(key)) this.requests.set(key, structuredClone(value)); }
  async completeRequest(key, value) { this.requests.set(key, structuredClone(value)); }
  async findOrCreateApplicantFolder(s, key) { return { id: key, name: s.reference }; }
  async upload(folder, file, index) { const found = this.uploads.find(x => x.folder === folder && x.index === index); if (found) return found; const result = { id: id(), name: file.name }; this.uploads.push({ ...result, folder, index }); return result; }
  async saveSubmission(value) { if (!this.submissions.some(x => x.id === value.id)) this.submissions.push(structuredClone(value)); }
  async listSubmissions() { return this.submissions; }
  async updateSubmission(value) { const i = this.submissions.findIndex(x => x.id === value.id); if (i < 0) throw new Error('missing'); this.submissions[i] = structuredClone(value); }
}
function form(title) { const q1 = id(), q2 = id(), cashier = id(), other = id(); return { id: id(), title_en: title, title_ar: title, questions: [{ id: q1, type: 'choice', label_en: 'Role', label_ar: 'الدور', required: true, options: [{ id: cashier, en: 'Cashier', ar: 'كاشير' }, { id: other, en: 'Other', ar: 'أخرى' }] }, { id: q2, type: 'text', label_en: 'Other role', label_ar: 'دور آخر', required: true, condition: { question_id: q1, equals: other } }] }; }
test('validates condition visibility and keeps hidden answers out', () => { const f = form('A'); assert.doesNotThrow(() => validateForm(f)); assert.throws(() => validateAnswers(f, { [f.questions[0].id]: f.questions[0].options[0].id, [f.questions[1].id]: 'x' }), e => e instanceof HttpError && e.code === 'HIDDEN_ANSWER'); assert.throws(() => validateAnswers(f, {}), /REQUIRED_ANSWER/); });
test('creates independent forms and preserves immutable published versions', async () => { const store = new MemoryStore(), service = new FormService(store), a = form('A'), b = form('B'); await service.saveDraft(a, 'owner'); await service.saveDraft(b, 'owner'); const pubA = await service.publish(a.id, true, 'owner'), pubB = await service.publish(b.id, true, 'owner'); assert.notEqual(pubA.version_id, pubB.version_id); const edited = structuredClone(a); edited.title_en = 'A changed'; await service.saveDraft(edited, 'owner'); const pubA2 = await service.publish(a.id, true, 'owner'); assert.equal((await store.getVersion(a.id, pubA.version_id)).form.title_en, 'A'); assert.equal((await store.getVersion(a.id, pubA2.version_id)).form.title_en, 'A changed'); assert.equal((await store.getPublication(b.id)).form.title_en, 'B'); });
test('resubmission returns the same reference and rejects request key reuse', async () => { const store = new MemoryStore(), service = new FormService(store), f = form('A'); f.questions = [f.questions[0]]; await service.saveDraft(f, 'owner'); const pub = await service.publish(f.id, true, 'owner'), payload = { request_key: id(), language: 'en', answers: { [f.questions[0].id]: f.questions[0].options[0].id } }; const first = await service.submit(f.id, pub.version_id, payload), again = await service.submit(f.id, pub.version_id, payload); assert.equal(first.reference, again.reference); assert.equal(store.submissions.length, 1); await assert.rejects(service.submit(f.id, pub.version_id, { ...payload, answers: {} }), e => e.code === 'REQUEST_KEY_CONFLICT'); });
test('copies a form with fresh stable question and option IDs', async () => { const store = new MemoryStore(), service = new FormService(store), f = form('A'); await service.saveDraft(f, 'owner'); const copy = await service.copyForm(f.id, 'owner'); assert.notEqual(copy.id, f.id); assert.notEqual(copy.questions[0].id, f.questions[0].id); assert.notEqual(copy.questions[0].options[0].id, f.questions[0].options[0].id); });
test('rejects a fake PDF and answers with unknown question IDs', async () => { const store = new MemoryStore(), service = new FormService(store), f = form('A'); f.questions = [{ id: id(), type: 'attachment', label_en: 'CV', label_ar: 'سيرة', required: true }]; await service.saveDraft(f, 'owner'); const pub = await service.publish(f.id, true, 'owner'); await assert.rejects(service.submit(f.id, pub.version_id, { request_key: id(), language: 'ar', answers: { [f.questions[0].id]: { id: id() } }, files: [{ id: id(), question_id: f.questions[0].id, name: 'cv.pdf', mime: 'application/pdf', data: Buffer.from('not pdf').toString('base64') }] }), e => e.code === 'FILE_CONTENT_MISMATCH'); await assert.rejects(service.submit(f.id, pub.version_id, { request_key: id(), language: 'ar', answers: { [id()]: 'bad' } }), e => e.code === 'UNKNOWN_ANSWER'); });
test('simultaneous identical submissions serialize and deduplicate', async () => { const store = new MemoryStore(), service = new FormService(store), f = form('A'); f.questions = [f.questions[0]]; await service.saveDraft(f, 'owner'); const pub = await service.publish(f.id, true, 'owner'), payload = { request_key: id(), language: 'ar', answers: { [f.questions[0].id]: f.questions[0].options[0].id } }; const results = await Promise.all([service.submit(f.id, pub.version_id, payload), service.submit(f.id, pub.version_id, payload)]); assert.equal(results[0].reference, results[1].reference); assert.equal(store.submissions.length, 1); });
test('stores the versioned form snapshot and maps attachment answers to Drive file IDs', async () => {
  const store = new MemoryStore(), service = new FormService(store), questionId = id(), uploadId = id();
  const f = { id: id(), title_en: 'CV form', title_ar: 'نموذج سيرة', questions: [{ id: questionId, type: 'attachment', label_en: 'CV', label_ar: 'السيرة', required: true }] };
  await service.saveDraft(f, 'owner'); const publication = await service.publish(f.id, true, 'owner');
  const pdf = Buffer.from('%PDF-1.7\n%%EOF\n').toString('base64');
  await service.submit(f.id, publication.version_id, { request_key: id(), language: 'ar', answers: { [questionId]: { id: uploadId } }, files: [{ id: uploadId, question_id: questionId, name: 'cv.pdf', mime: 'application/pdf', data: pdf }] });
  assert.equal(store.submissions.length, 1); assert.equal(store.submissions[0].form.title_en, 'CV form');
  assert.equal(store.submissions[0].answers[questionId].id, store.uploads[0].id); assert.equal(store.submissions[0].attachments[0].question_id, questionId);
});
test('conversion receipts are durable and idempotent for the deterministic HR applicant ID', async () => {
  const store = new MemoryStore(), service = new FormService(store), submission = { id: id(), reference: 'HR-2026-ABC12345' };
  store.submissions.push(structuredClone(submission));
  const applicant = `M-${submission.id}`, first = await service.markConverted(submission.id, applicant), second = await service.markConverted(submission.id, applicant);
  assert.equal(first.applicant_id, applicant); assert.equal(second.applicant_id, applicant); assert.equal(store.submissions.length, 1); assert.ok(store.submissions[0].converted_at);
  await assert.rejects(service.markConverted(submission.id, `M-${id()}`), e => e instanceof HttpError && e.code === 'SUBMISSION_ALREADY_CONVERTED');
});
