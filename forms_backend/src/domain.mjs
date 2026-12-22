import { createHash, randomUUID } from 'node:crypto';

export const QUESTION_TYPES = new Set(['text', 'number', 'date', 'choice', 'select', 'attachment']);
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;
const text = (v, max = 500) => typeof v === 'string' && v.trim().length <= max;
export const id = () => randomUUID();
export const digest = value => createHash('sha256').update(JSON.stringify(value)).digest('hex');
export class HttpError extends Error { constructor(status, code) { super(code); this.status = status; this.code = code; } }

export function validateQuestion(q) {
  if (!q || typeof q !== 'object' || !UUID.test(q.id ?? '') || !QUESTION_TYPES.has(q.type) ||
      !text(q.label_en, 240) || !q.label_en.trim() || !text(q.label_ar, 240) || !q.label_ar.trim() || typeof q.required !== 'boolean') throw new HttpError(400, 'INVALID_QUESTION');
  if (['choice', 'select'].includes(q.type)) {
    if (!Array.isArray(q.options) || q.options.length < 1 || q.options.length > 40 || q.options.some(o => !o || !UUID.test(o.id ?? '') || !text(o.en, 160) || !o.en.trim() || !text(o.ar, 160) || !o.ar.trim())) throw new HttpError(400, 'INVALID_OPTIONS');
  } else if (q.options != null && (!Array.isArray(q.options) || q.options.length)) throw new HttpError(400, 'UNEXPECTED_OPTIONS');
  if (q.condition != null && (!q.condition || !UUID.test(q.condition.question_id ?? '') || !text(q.condition.equals, 160))) throw new HttpError(400, 'INVALID_CONDITION');
  return q;
}
export function validateForm(form) {
  if (!form || typeof form !== 'object' || !UUID.test(form.id ?? '') || !text(form.title_en, 240) || !form.title_en.trim() || !text(form.title_ar, 240) || !form.title_ar.trim() || !Array.isArray(form.questions) || form.questions.length > 100) throw new HttpError(400, 'INVALID_FORM');
  const ids = new Set();
  for (const q of form.questions) { validateQuestion(q); if (ids.has(q.id)) throw new HttpError(400, 'DUPLICATE_QUESTION_ID'); ids.add(q.id); }
  const byId = new Map(form.questions.map(q => [q.id, q]));
  for (const q of form.questions) if (q.condition) { const source = byId.get(q.condition.question_id); if (!source) throw new HttpError(400, 'UNKNOWN_CONDITION_QUESTION'); if (!['choice', 'select'].includes(source.type) || !source.options.some(o => o.id === q.condition.equals)) throw new HttpError(400, 'INVALID_CONDITION_VALUE'); }
  return form;
}
export function validateAnswers(form, answers) {
  if (!answers || typeof answers !== 'object' || Array.isArray(answers) || Object.keys(answers).length > form.questions.length) throw new HttpError(400, 'INVALID_ANSWERS');
  const known = new Set(form.questions.map(q => q.id));
  for (const key of Object.keys(answers)) if (!known.has(key)) throw new HttpError(400, 'UNKNOWN_ANSWER');
  const visible = new Set();
  for (const q of form.questions) {
    const show = !q.condition || visible.has(q.condition.question_id) && answers[q.condition.question_id] === q.condition.equals;
    if (!show) { if (Object.hasOwn(answers, q.id)) throw new HttpError(400, 'HIDDEN_ANSWER'); continue; }
    visible.add(q.id);
    const value = answers[q.id];
    if (value == null || value === '') { if (q.required) throw new HttpError(400, 'REQUIRED_ANSWER'); continue; }
    const scalar = typeof value === 'string' || typeof value === 'number';
    if (q.type === 'text' && (!text(value, 4000))) throw new HttpError(400, 'INVALID_TEXT_ANSWER');
    if (q.type === 'number' && (typeof value !== 'number' || !Number.isFinite(value))) throw new HttpError(400, 'INVALID_NUMBER_ANSWER');
    if (q.type === 'date' && (typeof value !== 'string' || !/^\d{4}-\d{2}-\d{2}$/.test(value) || Number.isNaN(Date.parse(`${value}T00:00:00Z`)) || new Date(`${value}T00:00:00Z`).toISOString().slice(0, 10) !== value)) throw new HttpError(400, 'INVALID_DATE_ANSWER');
    if (['choice', 'select'].includes(q.type) && (!scalar || !q.options.some(o => o.id === value))) throw new HttpError(400, 'INVALID_OPTION_ANSWER');
    if (q.type === 'attachment' && (!value || typeof value !== 'object' || !UUID.test(value.id ?? ''))) throw new HttpError(400, 'INVALID_ATTACHMENT_ANSWER');
  }
}
export function decodeUpload(file) {
  if (!file || typeof file !== 'object' || !UUID.test(file.id ?? '') || !UUID.test(file.question_id ?? '') || !text(file.name, 180) || !text(file.mime, 80) || typeof file.data !== 'string') throw new HttpError(400, 'INVALID_UPLOAD');
  const allowed = new Map([['application/pdf', ['.pdf', '%PDF-']], ['image/jpeg', ['.jpg', '.jpeg', '\xff\xd8\xff']], ['image/png', ['.png', '\x89PNG\r\n\x1a\n']]]);
  const spec = allowed.get(file.mime), lower = file.name.toLowerCase();
  if (!spec || !spec.slice(0, -1).some(ext => lower.endsWith(ext))) throw new HttpError(415, 'UNSUPPORTED_FILE');
  const bytes = Buffer.from(file.data, 'base64');
  if (!bytes.length || bytes.length > 10 * 1024 * 1024 || bytes.toString('base64') !== file.data) throw new HttpError(413, 'INVALID_FILE_SIZE');
  const magic = Buffer.from(spec.at(-1), 'binary');
  if (!bytes.subarray(0, magic.length).equals(magic)) throw new HttpError(415, 'FILE_CONTENT_MISMATCH');
  return { id: file.id, question_id: file.question_id, name: file.name, mime: file.mime, bytes };
}

export class FormService {
  constructor(store) { this.store = store; this.submitLock = Promise.resolve(); }
  async list() { return this.store.listForms(); }
  async getPublic(formId) { const publication = await this.store.getPublication(formId); if (!publication?.active) throw new HttpError(404, 'FORM_NOT_FOUND'); return publication; }
  async saveDraft(form, actor) { validateForm(form); const current = await this.store.getDraft(form.id); const next = { ...form, updated_at: new Date().toISOString(), updated_by: actor }; await this.store.saveDraft(next); return next; }
  async copyForm(formId, actor) { const source = await this.store.getDraft(formId); if (!source) throw new HttpError(404, 'FORM_NOT_FOUND'); const copy = structuredClone(source), questionIds = new Map(copy.questions.map(q => [q.id, id()])), optionIds = new Map(copy.questions.flatMap(q => (q.options ?? []).map(o => [o.id, id()]))); copy.id = id(); copy.title_en += ' (Copy)'; copy.questions = copy.questions.map(q => ({ ...q, id: questionIds.get(q.id), options: q.options?.map(o => ({ ...o, id: optionIds.get(o.id) })), ...(q.condition ? { condition: { ...q.condition, question_id: questionIds.get(q.condition.question_id), equals: optionIds.get(q.condition.equals) ?? q.condition.equals } } : {}) })); copy.updated_by = actor; await this.store.saveDraft(copy); return copy; }
  async publish(formId, active, actor) { const draft = await this.store.getDraft(formId); if (!draft) throw new HttpError(404, 'FORM_NOT_FOUND'); validateForm(draft); const version = id(); const publication = { form_id: formId, version_id: version, active: !!active, form: structuredClone(draft), published_at: new Date().toISOString(), published_by: actor }; await this.store.publish(publication); return publication; }
  submit(formId, versionId, payload) { const run = this.submitLock.then(() => this.submitOnce(formId, versionId, payload), () => this.submitOnce(formId, versionId, payload)); this.submitLock = run.catch(() => {}); return run; }
  async submitOnce(formId, versionId, { request_key, language, answers, files = [] }) {
    if (!UUID.test(request_key ?? '') || !['ar', 'en'].includes(language) || !Array.isArray(files) || files.length > 12) throw new HttpError(400, 'INVALID_SUBMISSION');
    const publication = await this.store.getVersion(formId, versionId); if (!publication?.active) throw new HttpError(404, 'FORM_NOT_FOUND');
    const decoded = files.map(decodeUpload), fingerprint = digest({ formId, versionId, language, answers, files: decoded.map(f => ({ id: f.id, question_id: f.question_id, name: f.name, mime: f.mime, sha256: createHash('sha256').update(f.bytes).digest('hex') })) });
    const prior = await this.store.findRequest(request_key);
    if (prior && prior.fingerprint !== fingerprint) throw new HttpError(409, 'REQUEST_KEY_CONFLICT');
    if (prior?.state === 'complete') return prior.result;
    validateAnswers(publication.form, answers);
    const attachmentsByQuestion = new Map();
    for (const file of decoded) { const question = publication.form.questions.find(q => q.id === file.question_id && q.type === 'attachment'); if (!question || attachmentsByQuestion.has(question.id)) throw new HttpError(400, 'INVALID_ATTACHMENT_QUESTION'); attachmentsByQuestion.set(question.id, file); if (answers[question.id]?.id !== file.id) throw new HttpError(400, 'ATTACHMENT_ANSWER_MISMATCH'); }
    for (const q of publication.form.questions) if (q.type === 'attachment' && answers[q.id] != null && answers[q.id] !== '' && !attachmentsByQuestion.has(q.id)) throw new HttpError(400, 'ATTACHMENT_MISSING');
    const request = prior ?? { fingerprint, state: 'pending', submission_id: id(), reference: `HR-${new Date().getUTCFullYear()}-${randomUUID().slice(0, 8).toUpperCase()}` };
    if (!prior) await this.store.reserveRequest(request_key, request);
    const submission = { id: request.submission_id, reference: request.reference, form_id: formId, version_id: versionId, language, form: structuredClone(publication.form), answers, submitted_at: prior?.submitted_at ?? new Date().toISOString() };
    const folder = await this.store.findOrCreateApplicantFolder(submission, request_key);
    const attachments = [];
    for (let i = 0; i < decoded.length; i++) attachments.push({ question_id: decoded[i].question_id, name: decoded[i].name, mime: decoded[i].mime, ...(await this.store.upload(folder.id, decoded[i], i)) });
    const driveByClientId = new Map(decoded.map((file, i) => [file.id, attachments[i]]));
    const storedAnswers = structuredClone(answers);
    for (const q of publication.form.questions) if (q.type === 'attachment' && storedAnswers[q.id]?.id) storedAnswers[q.id] = driveByClientId.get(storedAnswers[q.id].id);
    submission.answers = storedAnswers;
    submission.attachments = attachments;
    await this.store.saveSubmission(submission);
    const result = { id: submission.id, reference: submission.reference, submitted_at: submission.submitted_at };
    await this.store.completeRequest(request_key, { ...request, state: 'complete', result });
    return result;
  }
  async inbox() { return this.store.listSubmissions(); }
  async markConverted(submissionId, applicantId) {
    if (!UUID.test(submissionId ?? '') || !/^M-[0-9a-f-]{36}$/i.test(applicantId ?? '')) throw new HttpError(400, 'INVALID_CONVERSION');
    const item = (await this.store.listSubmissions()).find(x => x.id === submissionId);
    if (!item) throw new HttpError(404, 'SUBMISSION_NOT_FOUND');
    if (item.converted_application_id && item.converted_application_id !== applicantId) throw new HttpError(409, 'SUBMISSION_ALREADY_CONVERTED');
    if (!item.converted_application_id) { item.converted_application_id = applicantId; item.converted_at = new Date().toISOString(); await this.store.updateSubmission(item); }
    return { submission_id: item.id, applicant_id: item.converted_application_id, converted_at: item.converted_at };
  }
}
