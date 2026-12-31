import test from 'node:test';
import assert from 'node:assert/strict';
import { FormService, HttpError, decodeFormImage, id, validateAnswers, validateForm } from '../src/domain.mjs';

class MemoryStore {
  constructor() { this.drafts = new Map(); this.versions = new Map(); this.requests = new Map(); this.submissions = []; this.uploads = []; }
  async listForms() { return [...this.drafts.values()].map(form => ({ form_id: form.id, form })); }
  async getDraft(key) { return this.drafts.get(key) ?? null; }
  async saveDraft(form) { this.drafts.set(form.id, structuredClone(form)); }
  async publish(pub) { for (const [key, value] of this.versions) if (value.form_id === pub.form_id) this.versions.set(key, { ...value, active: false }); this.versions.set(pub.version_id, structuredClone(pub)); }
  async getVersion(formId, versionId) { const row = this.versions.get(versionId); return row?.form_id === formId ? row : null; }
  async getPublication(formId) { return [...this.versions.values()].reverse().find(x => x.form_id === formId && x.active) ?? null; }
  async listVersions(formId) { return [...this.versions.values()].filter(x => x.form_id === formId).reverse(); }
  async setPublicationActive(formId, active) { const items=[...this.versions.entries()].filter(([, value])=>value.form_id===formId),selected=active?items.at(-1):items.find(([, value])=>value.active); if(!selected)return null; for(const [key,value] of items)this.versions.set(key,{...value,active:active&&key===selected[0]}); return this.versions.get(selected[0]); }
  async findRequest(key) { return this.requests.get(key) ?? null; }
  async reserveRequest(key, value) { if (!this.requests.has(key)) this.requests.set(key, structuredClone(value)); }
  async updatePendingRequest(key, value) { if (this.requests.get(key)?.state !== 'pending') throw new Error('not pending'); this.requests.set(key, structuredClone(value)); }
  async completeRequest(key, value) { this.requests.set(key, structuredClone(value)); }
  async findOrCreateApplicantFolder(s, key) { return { id: key, name: s.reference }; }
  async upload(folder, file, index) { const found = this.uploads.find(x => x.folder === folder && x.index === index); if (found) return found; const result = { id: id(), name: file.name }; this.uploads.push({ ...result, folder, index }); return result; }
  async saveSubmission(value) { if (!this.submissions.some(x => x.id === value.id)) this.submissions.push(structuredClone(value)); }
  async listSubmissions() { return this.submissions; }
  async updateSubmission(value) { const i = this.submissions.findIndex(x => x.id === value.id); if (i < 0) throw new Error('missing'); this.submissions[i] = structuredClone(value); }
}
function form(title) { const q1 = id(), q2 = id(), cashier = id(), other = id(); return { id: id(), title_en: title, title_ar: title, questions: [{ id: q1, type: 'choice', label_en: 'Role', label_ar: 'الدور', required: true, options: [{ id: cashier, en: 'Cashier', ar: 'كاشير' }, { id: other, en: 'Other', ar: 'أخرى' }] }, { id: q2, type: 'text', label_en: 'Other role', label_ar: 'دور آخر', required: true, condition: { question_id: q1, equals: other } }] }; }
test('supports the verified legacy form size and terminal department paths', () => {
  const oversized = form('Legacy'), questionId = oversized.questions[0].id;
  oversized.questions = Array.from({ length: 126 }, (_, index) => ({
    id: index === 0 ? questionId : id(), type: 'text',
    label_en: `Question ${index + 1}`, label_ar: `سؤال ${index + 1}`, required: false,
  }));
  oversized.questions[0] = {
    id: questionId, type: 'choice', label_en: 'E'.repeat(422), label_ar: 'ا'.repeat(443), required: false,
    options: [{ id: id(), en: 'E'.repeat(168), ar: 'ا'.repeat(126) }],
  };
  assert.doesNotThrow(() => validateForm(oversized));

  const departmentId = id(), accountingId = id(), managerId = id(),
    accountingChoice = id(), managerChoice = id();
  const branched = {
    id: id(), title_en: 'Recruitment', title_ar: 'توظيف', language: 'both',
    questions: [
      { id: departmentId, type: 'choice', label_en: 'Department', label_ar: 'القسم', required: true, options: [{ id: accountingChoice, en: 'Accounting', ar: 'المحاسبة' }, { id: managerChoice, en: 'Manager', ar: 'مدير' }] },
      { id: accountingId, type: 'text', label_en: 'Accounting detail', label_ar: 'تفصيل المحاسبة', required: true, section_id: id() },
      { id: managerId, type: 'text', label_en: 'Manager detail', label_ar: 'تفصيل الإدارة', required: true, section_id: id() },
    ],
  };
  const commonId = id(), accountingSection = branched.questions[1].section_id,
    managerSection = branched.questions[2].section_id;
  branched.questions[0].section_id = commonId;
  branched.sections = [
    { id: commonId, title_en: 'Application', title_ar: 'الطلب', transitions: [{ question_id: departmentId, equals: accountingChoice, target_section_id: accountingSection }, { question_id: departmentId, equals: managerChoice, target_section_id: managerSection }] },
    { id: accountingSection, title_en: 'Accounting', title_ar: 'المحاسبة', terminal: true },
    { id: managerSection, title_en: 'Management', title_ar: 'الإدارة', terminal: true },
  ];
  assert.doesNotThrow(() => validateForm(branched));
  assert.doesNotThrow(() => validateAnswers(branched, { [departmentId]: accountingChoice, [accountingId]: 'ok' }));
  assert.throws(() => validateAnswers(branched, { [departmentId]: accountingChoice, [accountingId]: 'ok', [managerId]: 'hidden' }), e => e instanceof HttpError && e.code === 'HIDDEN_ANSWER');
});
test('validates condition visibility and keeps hidden answers out', () => { const f = form('A'); assert.doesNotThrow(() => validateForm(f)); assert.throws(() => validateAnswers(f, { [f.questions[0].id]: f.questions[0].options[0].id, [f.questions[1].id]: 'x' }), e => e instanceof HttpError && e.code === 'HIDDEN_ANSWER'); assert.throws(() => validateAnswers(f, {}), /REQUIRED_ANSWER/); });
test('creates independent forms and preserves immutable published versions', async () => { const store = new MemoryStore(), service = new FormService(store), a = form('A'), b = form('B'); await service.saveDraft(a, 'owner'); await service.saveDraft(b, 'owner'); const pubA = await service.publish(a.id, true, 'owner'), pubB = await service.publish(b.id, true, 'owner'); assert.notEqual(pubA.version_id, pubB.version_id); const edited = structuredClone(a); edited.title_en = 'A changed'; await service.saveDraft(edited, 'owner'); const pubA2 = await service.publish(a.id, true, 'owner'); assert.equal((await store.getVersion(a.id, pubA.version_id)).form.title_en, 'A'); assert.equal((await store.getVersion(a.id, pubA2.version_id)).form.title_en, 'A changed'); assert.equal((await store.getPublication(b.id)).form.title_en, 'B'); });
test('resubmission returns the same reference and rejects request key reuse', async () => { const store = new MemoryStore(), service = new FormService(store), f = form('A'); f.questions = [f.questions[0]]; await service.saveDraft(f, 'owner'); const pub = await service.publish(f.id, true, 'owner'), payload = { request_key: id(), language: 'en', answers: { [f.questions[0].id]: f.questions[0].options[0].id } }; const first = await service.submit(f.id, pub.version_id, payload), again = await service.submit(f.id, pub.version_id, payload); assert.equal(first.reference, again.reference); assert.equal(store.submissions.length, 1); await assert.rejects(service.submit(f.id, pub.version_id, { ...payload, answers: {} }), e => e.code === 'REQUEST_KEY_CONFLICT'); });
test('copies a form with fresh stable question and option IDs', async () => { const store = new MemoryStore(), service = new FormService(store), f = form('A'); await service.saveDraft(f, 'owner'); const copy = await service.copyForm(f.id, 'owner'); assert.notEqual(copy.id, f.id); assert.notEqual(copy.questions[0].id, f.questions[0].id); assert.notEqual(copy.questions[0].options[0].id, f.questions[0].options[0].id); });
test('incomplete drafts save, while publishing still requires complete labels', async () => {
  const store = new MemoryStore(), service = new FormService(store), f = form('Draft');
  f.questions = [
    { id: id(), type: 'text', label_en: '', label_ar: '', required: true },
    { id: id(), type: 'choice', label_en: '', label_ar: '', required: true, options: [] },
  ];
  await assert.doesNotReject(service.saveDraft(f, 'owner'));
  await assert.rejects(service.publish(f.id, true, 'owner'), e => e.code === 'INVALID_QUESTION');
  const noOptions = form('Choice draft');
  noOptions.language = 'en';
  noOptions.questions = [{ id: id(), type: 'choice', label_en: 'Choice', label_ar: '', required: true, options: [] }];
  await assert.doesNotReject(service.saveDraft(noOptions, 'owner'));
  await assert.rejects(service.publish(noOptions.id, true, 'owner'), e => e.code === 'INVALID_OPTIONS');
});
test('pause and resume preserve the published version despite unpublished edits', async () => {
  const store = new MemoryStore(), service = new FormService(store), f = form('Stable publication');
  f.questions = [f.questions[0]];
  await service.saveDraft(f, 'owner');
  const published = await service.publish(f.id, true, 'owner');
  const draft = structuredClone(f); draft.title_en = 'Unpublished title'; await service.saveDraft(draft, 'owner');
  await service.setActive(f.id, false, 'owner');
  assert.equal(await store.getPublication(f.id), null);
  assert.equal(store.versions.size, 1);
  assert.equal(store.versions.get(published.version_id).form.title_en, 'Stable publication');
  const resumed = await service.setActive(f.id, true, 'owner');
  assert.equal(resumed.version_id, published.version_id);
  assert.equal(resumed.form.title_en, 'Stable publication');
  assert.equal(store.versions.size, 1);
});
test('soft deleting and restoring a form preserves its versions and submissions', async () => {
  const store = new MemoryStore(), service = new FormService(store), f = form('Preserved'); f.questions=[f.questions[0]];
  await service.saveDraft(f, 'owner'); const pub = await service.publish(f.id, true, 'owner');
  const submission = { id: id(), form_id: f.id, version_id: pub.version_id }; store.submissions.push(submission);
  await service.deleteForm(f.id, 'owner');
  assert.equal((await store.getDraft(f.id)).deleted, true);
  assert.equal(await store.getPublication(f.id), null);
  assert.equal(store.versions.size, 1); assert.equal(store.submissions[0].id, submission.id);
  await assert.rejects(service.getPublic(f.id), e => e.code === 'FORM_NOT_FOUND');
  await service.restoreDeleted(f.id, 'owner');
  assert.equal((await store.getDraft(f.id)).deleted, false);
  assert.equal(await store.getPublication(f.id), null);
  assert.equal(store.submissions.length, 1);
});
test('rejects a fake PDF and answers with unknown question IDs', async () => { const store = new MemoryStore(), service = new FormService(store), f = form('A'); f.questions = [{ id: id(), type: 'attachment', label_en: 'CV', label_ar: 'سيرة', required: true }]; await service.saveDraft(f, 'owner'); const pub = await service.publish(f.id, true, 'owner'); await assert.rejects(service.submit(f.id, pub.version_id, { request_key: id(), language: 'ar', answers: { [f.questions[0].id]: { id: id() } }, files: [{ id: id(), question_id: f.questions[0].id, name: 'cv.pdf', mime: 'application/pdf', data: Buffer.from('not pdf').toString('base64') }] }), e => e.code === 'FILE_CONTENT_MISMATCH'); await assert.rejects(service.submit(f.id, pub.version_id, { request_key: id(), language: 'ar', answers: { [id()]: 'bad' } }), e => e.code === 'UNKNOWN_ANSWER'); });
test('simultaneous identical submissions serialize and deduplicate', async () => { const store = new MemoryStore(), service = new FormService(store), f = form('A'); f.questions = [f.questions[0]]; await service.saveDraft(f, 'owner'); const pub = await service.publish(f.id, true, 'owner'), payload = { request_key: id(), language: 'ar', answers: { [f.questions[0].id]: f.questions[0].options[0].id } }; const results = await Promise.all([service.submit(f.id, pub.version_id, payload), service.submit(f.id, pub.version_id, payload)]); assert.equal(results[0].reference, results[1].reference); assert.equal(store.submissions.length, 1); });
test('stores the versioned form snapshot and maps attachment answers to Drive file IDs', async () => {
  const store = new MemoryStore(), service = new FormService(store), questionId = id(), uploadId = id();
  const f = { id: id(), title_en: 'CV form', title_ar: 'نموذج سيرة', questions: [{ id: questionId, type: 'attachment', label_en: 'CV', label_ar: 'السيرة', required: true }] };
  await service.saveDraft(f, 'owner'); const publication = await service.publish(f.id, true, 'owner');
  const pdf = Buffer.from('%PDF-1.7\n%%EOF\n').toString('base64');
  const requestKey = id();
  await service.submit(f.id, publication.version_id, { request_key: requestKey, language: 'ar', answers: { [questionId]: { id: uploadId } }, files: [{ id: uploadId, question_id: questionId, name: 'cv.pdf', mime: 'application/pdf', data: pdf }] });
  assert.equal(store.submissions.length, 1); assert.equal(store.submissions[0].form.title_en, 'CV form');
  assert.equal(store.submissions[0].answers[questionId].id, store.uploads[0].id); assert.equal(store.submissions[0].attachments[0].question_id, questionId);
  assert.equal(store.uploads[0].folder.id, requestKey);
});
test('conversion receipts are durable and idempotent for the deterministic HR applicant ID', async () => {
  const store = new MemoryStore(), service = new FormService(store), submission = { id: id(), reference: 'HR-2026-ABC12345' };
  store.submissions.push(structuredClone(submission));
  const applicant = `M-${submission.id}`, first = await service.markConverted(submission.id, applicant), second = await service.markConverted(submission.id, applicant);
  assert.equal(first.applicant_id, applicant); assert.equal(second.applicant_id, applicant); assert.equal(store.submissions.length, 1); assert.ok(store.submissions[0].converted_at);
  await assert.rejects(service.markConverted(submission.id, `M-${id()}`), e => e instanceof HttpError && e.code === 'SUBMISSION_ALREADY_CONVERTED');
});
test('condition graph rejects cycles and self-reference and saves parents before children', () => {
  const f=form('Dependencies'), [parent,child]=f.questions;
  f.questions=[child,parent]; validateForm(f); assert.deepEqual(f.questions.map(q=>q.id),[parent.id,child.id]);
  f.questions[0].condition={question_id:f.questions[0].id,equals:f.questions[0].options[0].id};
  assert.throws(()=>validateForm(f),e=>e.code==='SELF_CONDITION');
  const cycle=form('Cycle'), [a,b]=cycle.questions; b.type='choice'; b.options=[{id:id(),en:'yes',ar:'نعم'}]; a.condition={question_id:b.id,equals:b.options[0].id}; b.condition={question_id:a.id,equals:a.options[0].id};
  assert.throws(()=>validateForm(cycle),e=>e.code==='CONDITION_CYCLE');
});
test('stable applicant field keys are unique and independent of labels', () => {
  const f=form('Mapping'); f.questions[0].field_key='department'; f.questions[0].label_en='Position'; f.questions[1].field_key='phone'; f.questions[1].label_en='Contact number';
  assert.doesNotThrow(()=>validateForm(f)); f.questions[1].field_key='department';
  assert.throws(()=>validateForm(f),e=>e.code==='DUPLICATE_FIELD_KEY');
});
test('image URLs must use HTTPS and cannot include embedded credentials', () => {
  const f = form('Images'); f.image_url = 'https://example.com/header.png';
  f.questions[0].image_url = 'https://example.com/question.png';
  assert.doesNotThrow(() => validateForm(f));
  f.image_url = 'http://example.com/header.png';
  assert.throws(() => validateForm(f), e => e.code === 'INVALID_FORM');
  f.image_url = 'https://example.com/header.png';
  f.questions[0].image_url = 'https://user:pass@example.com/question.png';
  assert.throws(() => validateForm(f), e => e.code === 'INVALID_QUESTION');
});
test('device form images validate signature, extension, and size before storage', () => {
  const png = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
  const file = { id: id(), name: 'logo.png', mime: 'image/png', data: png.toString('base64') };
  assert.deepEqual(decodeFormImage(file).bytes, png);
  assert.throws(() => decodeFormImage({ ...file, mime: 'image/jpeg' }), e => e.code === 'UNSUPPORTED_IMAGE');
  assert.throws(() => decodeFormImage({ ...file, data: Buffer.from('not an image').toString('base64') }), e => e.code === 'IMAGE_CONTENT_MISMATCH');
  assert.throws(() => decodeFormImage({ ...file, data: Buffer.alloc(5 * 1024 * 1024 + 1).toString('base64') }), e => e.code === 'INVALID_IMAGE_SIZE');
});
test('section routes skip unanswered required pages and only route forward', () => {
  const f = form('Sections'), first = id(), middle = id(), final = id(), answer = f.questions[0].options[0].id;
  f.sections = [
    { id: first, title_en: 'Start', title_ar: 'بداية', transitions: [{ question_id: f.questions[0].id, equals: answer, target_section_id: final }] },
    { id: middle, title_en: 'Middle', title_ar: 'وسط' },
    { id: final, title_en: 'Final', title_ar: 'نهاية' },
  ];
  f.questions[0].section_id = first;
  f.questions[1].section_id = middle;
  f.questions.push({ id: id(), type: 'text', label_en: 'Final answer', label_ar: 'إجابة أخيرة', required: true, section_id: final });
  assert.doesNotThrow(() => validateForm(f));
  assert.doesNotThrow(() => validateAnswers(f, { [f.questions[0].id]: answer, [f.questions[2].id]: 'done' }));
  assert.throws(() => validateAnswers(f, { [f.questions[0].id]: f.questions[0].options[1].id }), e => e.code === 'REQUIRED_ANSWER');
  f.sections[0].transitions[0].target_section_id = first;
  assert.throws(() => validateForm(f), e => e.code === 'INVALID_SECTION_TRANSITION');
});
test('accepts multiple jobs sharing one section with isolated conditional questions', () => {
  const f = form('Shared role group'), selector = f.questions[0];
  const [cashier, other] = selector.options;
  const start = id(), jobs = id(), common = id();
  selector.section_id = start;
  f.questions = [
    selector,
    { id: id(), type: 'text', label_en: 'Cashier experience', label_ar: 'خبرة أمين الصندوق', required: false, section_id: jobs, conditions: [{ question_id: selector.id, equals: cashier.id }] },
    { id: id(), type: 'text', label_en: 'Other experience', label_ar: 'خبرة أخرى', required: false, section_id: jobs, conditions: [{ question_id: selector.id, equals: other.id }] },
  ];
  f.sections = [
    { id: start, kind: 'shared', title_en: 'Application', title_ar: 'الطلب', transitions: [
      { question_id: selector.id, equals: cashier.id, target_section_id: jobs },
      { question_id: selector.id, equals: other.id, target_section_id: jobs },
    ] },
    { id: jobs, kind: 'job_group', title_en: 'Job-specific questions', title_ar: 'أسئلة الوظائف', transitions: [] },
    { id: common, kind: 'shared', title_en: 'Common details', title_ar: 'بيانات مشتركة', terminal: true, transitions: [] },
  ];
  assert.doesNotThrow(() => validateForm(f));
  const [cashierQuestion, otherQuestion] = f.questions.slice(1);
  assert.doesNotThrow(() => validateAnswers(f, { [selector.id]: cashier.id, [cashierQuestion.id]: 'ok' }));
  assert.throws(
    () => validateAnswers(f, { [selector.id]: cashier.id, [cashierQuestion.id]: 'ok', [otherQuestion.id]: 'hidden' }),
    error => error instanceof HttpError && error.code === 'HIDDEN_ANSWER',
  );
});
test('copying a routed form remaps route question, option, and section IDs', async () => {
  const store = new MemoryStore(), service = new FormService(store), f = form('Routed copy'), first = id(), next = id();
  f.sections = [
    { id: first, title_en: 'One', title_ar: 'واحد', transitions: [{ question_id: f.questions[0].id, equals: f.questions[0].options[0].id, target_section_id: next }] },
    { id: next, title_en: 'Two', title_ar: 'اثنان' },
  ];
  f.questions[0].section_id = first;
  await service.saveDraft(f, 'owner');
  const copy = await service.copyForm(f.id, 'owner'), route = copy.sections[0].transitions[0];
  assert.notEqual(copy.sections[0].id, first);
  assert.notEqual(route.question_id, f.questions[0].id);
  assert.notEqual(route.equals, f.questions[0].options[0].id);
  assert.equal(route.target_section_id, copy.sections[1].id);
  assert.doesNotThrow(() => validateForm(copy));
});
test('inactive form versions reject submissions even after prior publication', async () => {
  const store=new MemoryStore(), service=new FormService(store), f=form('Stopped'); f.questions=[f.questions[0]];
  await service.saveDraft(f,'owner'); const active=await service.publish(f.id,true,'owner'); await service.publish(f.id,false,'owner');
  await assert.rejects(service.submit(f.id,active.version_id,{request_key:id(),language:'en',answers:{[f.questions[0].id]:f.questions[0].options[0].id}}),e=>e.code==='FORM_NOT_FOUND');
});
test('completed retry returns the stored receipt after the form is unpublished', async () => {
  const store=new MemoryStore(), service=new FormService(store), f=form('Stopped after receipt'); f.questions=[f.questions[0]];
  await service.saveDraft(f,'owner'); const active=await service.publish(f.id,true,'owner'), payload={request_key:id(),language:'en',answers:{[f.questions[0].id]:f.questions[0].options[0].id}};
  const first=await service.submit(f.id,active.version_id,payload); await service.publish(f.id,false,'owner');
  const retry=await service.submit(f.id,active.version_id,payload);
  assert.deepEqual(retry,first); assert.equal(store.submissions.length,1);
  await assert.rejects(service.submit(f.id,active.version_id,{...payload,request_key:id()}),e=>e.code==='FORM_NOT_FOUND');
});
test('retry after receipt completion failure preserves timestamp and does not duplicate submission', async () => {
  const store=new MemoryStore(), service=new FormService(store), f=form('Retry'); f.questions=[f.questions[0]];
  const original=store.completeRequest.bind(store); let fail=true; store.completeRequest=async(...args)=>{if(fail){fail=false;throw new Error('synthetic completion outage');}return original(...args);};
  await service.saveDraft(f,'owner'); const pub=await service.publish(f.id,true,'owner'),payload={request_key:id(),language:'en',answers:{[f.questions[0].id]:f.questions[0].options[0].id}};
  await assert.rejects(service.submit(f.id,pub.version_id,payload),/synthetic completion outage/); const timestamp=store.requests.get(payload.request_key).submitted_at;
  const result=await service.submit(f.id,pub.version_id,payload); assert.equal(result.id,store.submissions[0].id); assert.equal(store.submissions.length,1); assert.equal(store.submissions[0].submitted_at,timestamp); assert.equal(store.requests.get(payload.request_key).state,'complete');
});
test('V2 validates multiple conditions with all and any visibility semantics', () => {
  const f = form('V2 conditions'), [sourceA, sourceB, child] = [form('x').questions[0], form('y').questions[0], form('z').questions[0]];
  child.type = 'text'; child.options = undefined; child.condition = undefined;
  f.questions = [sourceA, sourceB, child];
  child.condition = { question_id: sourceA.id, equals: sourceA.options[0].id };
  child.conditions = [{ question_id: sourceB.id, equals: sourceB.options[0].id }];
  child.condition_operator = 'all';
  validateForm(f);
  assert.throws(() => validateAnswers(f, { [sourceA.id]: sourceA.options[0].id, [sourceB.id]: sourceB.options[1].id, [child.id]: 'shown incorrectly' }), e => e.code === 'HIDDEN_ANSWER');
  child.condition_operator = 'any';
  assert.doesNotThrow(() => validateAnswers(f, { [sourceA.id]: sourceA.options[0].id, [sourceB.id]: sourceB.options[1].id, [child.id]: 'visible by first rule' }));
});
test('V2 supports new question types and multi attachment answers', () => {
  const f = { id: id(), language: 'en', title_en: 'V2', title_ar: '', questions: [
    { id: id(), type: 'time', label_en: 'Start time', required: true },
    { id: id(), type: 'multi_choice', label_en: 'Skills', required: true, options: [{ id: id(), en: 'A' }, { id: id(), en: 'B' }] },
    { id: id(), type: 'attachments', label_en: 'Documents', required: true },
  ] };
  validateForm(f);
  assert.doesNotThrow(() => validateAnswers(f, { [f.questions[0].id]: '09:30', [f.questions[1].id]: [f.questions[1].options[0].id], [f.questions[2].id]: [{ id: id() }, { id: id() }] }));
  assert.throws(() => validateAnswers(f, { [f.questions[0].id]: '25:90', [f.questions[1].id]: [f.questions[1].options[0].id], [f.questions[2].id]: [{ id: id() }] }), e => e.code === 'INVALID_TIME_ANSWER');
});
test('archiving preserves submissions and history while preventing public access', async () => {
  const store = new MemoryStore(), service = new FormService(store), f = form('Archive');
  await service.saveDraft(f, 'owner'); const published = await service.publish(f.id, true, 'owner');
  const oldSubmission = { id: id(), form_id: f.id }; store.submissions.push(oldSubmission);
  await service.archive(f.id, 'owner');
  assert.equal(store.submissions.length, 1);
  assert.equal((await store.getVersion(f.id, published.version_id)).active, false);
  await assert.rejects(service.getPublic(f.id), e => e.code === 'FORM_NOT_FOUND');
  await service.restore(f.id, 'owner');
  assert.equal((await store.getDraft(f.id)).archived, false);
  assert.equal(store.submissions.length, 1);
});
test('expired published forms are closed to new public submissions', async () => {
  const store = new MemoryStore(), service = new FormService(store), f = form('Expired');
  f.expires_at = '2000-01-01T00:00:00.000Z'; await service.saveDraft(f, 'owner'); await service.publish(f.id, true, 'owner');
  await assert.rejects(service.getPublic(f.id), e => e.status === 410 && e.code === 'FORM_CLOSED');
});
